package main

// Launcher window backend: a small HTTP server on 127.0.0.1 (random port) serves the page
// ui/index.html and a JSON API. The window (window_windows.go: WebView2; elsewhere the
// default browser) just shows that page. Every request needs the random token and a
// 127.0.0.1 Host header, so other web pages on this computer cannot use the API.

import (
	"crypto/rand"
	"embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"net"
	"net/http"
	"runtime"
	"strings"
	"sync"
	"time"
)

//go:embed ui
var uiFiles embed.FS

// SyncStatus: what the tray shows about the Questbond sync, for the window.
type SyncStatus struct {
	LastUp   time.Time `json:"lastUp"`
	LastSync time.Time `json:"lastSync"`
	Own      []string  `json:"own"`
	Friends  []string  `json:"friends"`
	Err      string    `json:"err"`
	// NoQuestbond: Questbond is not installed, so there is no sync.
	NoQuestbond bool `json:"noQuestbond"`
}

// Host is what the launcher needs from the tray (tests use a fake).
type Host interface {
	Config() Config
	Update(func(c *Config))
	Sync() SyncStatus
	SyncNow()
	PickWoW() // dialog; saves and reloads
	ChangeCode()
	CopyCode() error
	SetAutostart(on bool) error
	Autostart() bool
	OpenLog()
	Restart()
	Notify(msg string)
}

type Launcher struct {
	host  Host
	api   string
	exe   string
	appOS string
	log   func(string)

	op sync.Mutex // one addon operation at a time

	mu       sync.Mutex
	cat      *Catalog
	catErr   string
	checked  time.Time
	busy     string // addon being installed/removed, or "*" for all / check
	notice   string // last result line
	news     bool   // something was installed since the start: /reload in game
	appReady string // downloaded app version, active after a restart
	cleaned  []string
	takeover string          // "Hearthbound" etc.: Questbond was installed as its successor
	fresh    map[string]bool // catalog addons that are new since the last catalog the user saw
	relCache *ReleaseCache   // ETag of the releases API (Refresh every 5 minutes)
	lastRef  time.Time       // last catalog refresh (throttles the refresh on opening the window)
	// Last update check (Check: at start, every 30 minutes, "Nach Updates suchen") and its
	// result, for versions.txt in "Feedback senden" (checkDone).
	upChecked time.Time
	upResult  string

	fb feedbackState // "Feedback senden" (feedback.go, launcher_feedback.go)

	token string
	url   string
}

func NewLauncher(host Host, api, exe string, log func(string)) *Launcher {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return &Launcher{host: host, api: api, exe: exe, appOS: runtime.GOOS, log: log, token: hex.EncodeToString(b), relCache: &ReleaseCache{}}
}

func (l *Launcher) updater() *Updater {
	u := NewUpdater(l.api, l.host.Config().WoW, l.exe)
	u.Log = l.log
	u.Cache = l.relCache
	return u
}

func (l *Launcher) set(f func()) {
	l.mu.Lock()
	f()
	l.mu.Unlock()
}

// Check reads the newest release, updates installed addons if allowed and fetches a newer
// app. Called at start, every 30 minutes and from the window. It never installs a missing
// addon, except Questbond as the successor of Hearthbound / GruppenStand (Takeover).
// Returns what was installed.
func (l *Launcher) Check() []string {
	l.op.Lock()
	defer l.op.Unlock()
	l.CheckFeedbackSoon()
	l.set(func() { l.busy = "*" })
	defer l.set(func() { l.busy = "" })
	u := l.updater()
	c, err := l.loadCatalog(u)
	if err != nil {
		l.log("Update-Prüfung: " + err.Error())
		l.set(func() { l.catErr, l.checked = err.Error(), time.Now() })
		l.checkDone(nil, []string{"Katalog: " + err.Error()}, "")
		return nil
	}
	l.applyCatalog(c)
	cfg := l.host.Config()
	var done, errs []string
	if IsWoWDir(cfg.WoW) {
		if old, v, err := u.Takeover(c); old != "" {
			if err != nil {
				l.log("Questbond als Ersatz für " + old + ": " + err.Error())
				errs = append(errs, "Questbond als Ersatz für "+old+": "+err.Error())
			} else {
				done = append(done, "Questbond "+v)
				l.set(func() { l.takeover = old })
				l.host.SyncNow()
			}
		}
	}
	note := ""
	if !IsWoWDir(cfg.WoW) {
		note = "kein WoW-Ordner"
	} else if cfg.autoUpdate() {
		upd, uerr := u.AutoUpdate(c, false)
		done = append(done, upd...)
		err = uerr
		if uerr != nil {
			errs = append(errs, "Addons: "+uerr.Error())
		}
	} else {
		note = "Addon-Auto-Update aus"
	}
	l.installed(done, err)
	if v, err := u.DownloadApp(c, l.appOS); err != nil {
		l.log("App-Update: " + err.Error())
		errs = append(errs, "App-Update: "+err.Error())
	} else {
		l.set(func() { l.appReady = v })
		if v != "" {
			done = append(done, "Launcher "+v+" bereit (aktiv nach Neustart)")
		}
	}
	l.checkDone(done, errs, note)
	return done
}

// checkDone keeps the time and result of the last update check (Check) for versions.txt in
// "Feedback senden": "aktualisiert: …", "nichts zu tun" or "Fehler: …".
func (l *Launcher) checkDone(done, errs []string, note string) {
	var parts []string
	if len(done) > 0 {
		parts = append(parts, "aktualisiert: "+strings.Join(done, ", "))
	}
	if len(errs) > 0 {
		parts = append(parts, "Fehler: "+strings.Join(errs, "; "))
	}
	if len(parts) == 0 {
		parts = append(parts, "nichts zu tun")
	}
	res := strings.Join(parts, "; ")
	if note != "" {
		res += " (" + note + ")"
	}
	l.set(func() { l.upChecked, l.upResult = time.Now(), res })
}

// loadCatalog reads the newest release and its catalog; an unchanged release (304) keeps the
// catalog already loaded without downloading addons.json again.
func (l *Launcher) loadCatalog(u *Updater) (*Catalog, error) {
	r, err := u.Latest()
	if err != nil {
		return nil, err
	}
	if cur := l.catalog(); cur != nil && cur.rel == r {
		return cur, nil
	}
	return u.Catalog(r)
}

// applyCatalog shows a catalog: addons not seen before are marked "new" at once, and each new
// addon is announced once with a notification ("Neues Addon verfügbar: Tavern Hold'em"). The
// very first catalog is the baseline: nothing is new.
func (l *Launcher) applyCatalog(c *Catalog) {
	cfg := l.host.Config()
	var announce []string
	l.set(func() {
		l.cat, l.catErr, l.checked, l.lastRef = c, "", time.Now(), time.Now()
		if cfg.KnownAddons == nil {
			return
		}
		for _, a := range c.Addons {
			if !containsFold(cfg.KnownAddons, a.Name) {
				if l.fresh == nil {
					l.fresh = map[string]bool{}
				}
				l.fresh[strings.ToLower(a.Name)] = true
				if !containsFold(cfg.AnnouncedAddons, a.Name) {
					announce = append(announce, a.Name)
				}
			}
		}
	})
	if cfg.KnownAddons == nil {
		names := []string{}
		for _, a := range c.Addons {
			names = append(names, a.Name)
		}
		l.host.Update(func(c *Config) { c.KnownAddons = names })
		return
	}
	if len(announce) == 0 {
		return
	}
	l.host.Update(func(c *Config) { c.AnnouncedAddons = append(c.AnnouncedAddons, announce...) })
	// Only addons that are not installed yet are worth a notification.
	var titles []string
	for _, s := range c.Status(cfg.WoW) {
		if s.State == StMissing && containsFold(announce, s.Name) {
			titles = append(titles, s.Title)
		}
	}
	if len(titles) > 0 {
		l.log("Neues Addon im Katalog: " + strings.Join(titles, ", "))
		l.host.Notify("Neues Addon verfügbar / new addon available: " + strings.Join(titles, ", "))
	}
}

// Refresh fetches the catalog only (no installs, no app update): at start via Check, every
// 5 minutes and when the window opens. Skipped while an addon operation or Check runs.
func (l *Launcher) Refresh() {
	if !l.op.TryLock() {
		return
	}
	defer l.op.Unlock()
	c, err := l.loadCatalog(l.updater())
	if err != nil {
		l.log("Katalog: " + err.Error())
		l.set(func() { l.catErr, l.checked, l.lastRef = err.Error(), time.Now(), time.Now() })
		return
	}
	l.applyCatalog(c)
}

// RefreshSoon starts a Refresh in the background unless one ran in the last 20 seconds.
func (l *Launcher) RefreshSoon() {
	l.mu.Lock()
	due := time.Since(l.lastRef) >= 20*time.Second
	if due {
		l.lastRef = time.Now()
	}
	l.mu.Unlock()
	if due {
		go l.Refresh()
	}
}

func (l *Launcher) installed(done []string, err error) {
	l.set(func() {
		if len(done) > 0 {
			l.news = true
			l.notice = "installed:" + strings.Join(done, ", ")
		}
		if err != nil {
			l.notice = "error:" + err.Error()
		}
	})
	if len(done) > 0 {
		l.host.Notify("Installiert / installed: " + strings.Join(done, ", ") + ". /reload")
	}
}

// addonOp installs, updates or removes one addon ("" + "update-all" = every update).
func (l *Launcher) addonOp(action, name string) {
	l.op.Lock()
	defer l.op.Unlock()
	l.mu.Lock()
	c := l.cat
	l.busy = name
	if action == "update-all" {
		l.busy = "*"
	}
	l.mu.Unlock()
	defer l.set(func() { l.busy = "" })
	if c == nil {
		l.set(func() { l.notice = "error:Katalog nicht geladen / catalog not loaded" })
		return
	}
	u := l.updater()
	switch action {
	case "install", "update":
		v, err := u.Install(c, name)
		if err != nil {
			l.installed(nil, err)
		} else {
			l.installed([]string{name + " " + v}, nil)
			if strings.EqualFold(name, "Questbond") {
				l.host.SyncNow() // the sync starts once Questbond is there
			}
		}
	case "update-all":
		done, err := u.AutoUpdate(c, false)
		l.installed(done, err)
		if len(done) == 0 && err == nil {
			l.set(func() { l.notice = "uptodate:" })
		}
	case "remove":
		if err := u.Remove(c, name); err != nil {
			l.set(func() { l.notice = "error:" + err.Error() })
		} else {
			l.set(func() { l.notice = "removed:" + name })
		}
	}
}

type launcherState struct {
	Version    string        `json:"version"`
	WoW        string        `json:"wow"`
	WoWOk      bool          `json:"wowOk"`
	Release    string        `json:"release"`
	Checked    time.Time     `json:"checked"`
	CatErr     string        `json:"catErr"`
	Busy       string        `json:"busy"`
	Notice     string        `json:"notice"`
	News       bool          `json:"news"`
	AppReady   string        `json:"appReady"`
	Cleaned    []string      `json:"cleaned"`   // removed leftovers of Hearthbound / GruppenStand
	Takeover   string        `json:"takeover"`  // Questbond installed by itself as successor of this addon
	Questbond  bool          `json:"questbond"` // Questbond installed: the group sync runs
	AutoUpdate bool          `json:"autoUpdate"`
	Autostart  bool          `json:"autostart"`
	Code       string        `json:"code"` // masked
	Sync       SyncStatus    `json:"sync"`
	Addons     []AddonStatus `json:"addons"`
	// Feedback: the group code is on the feedback worker's allow list, the button is shown.
	Feedback bool `json:"feedback"`
	// FeedbackQuestions: number of open follow-up questions (a dot on the button).
	FeedbackQuestions int `json:"feedbackQuestions"`
}

func maskCode(code string) string {
	if len(code) <= 7 {
		return code
	}
	return code[:7] + strings.Repeat("•", len(code)-7)
}

func (l *Launcher) State() launcherState {
	cfg := l.host.Config()
	l.mu.Lock()
	s := launcherState{Version: Version, WoW: cfg.WoW, WoWOk: IsWoWDir(cfg.WoW), Checked: l.checked,
		CatErr: l.catErr, Busy: l.busy, Notice: l.notice, News: l.news, AppReady: l.appReady,
		AutoUpdate: cfg.autoUpdate(), Code: maskCode(cfg.Code), Cleaned: append([]string{}, l.cleaned...),
		Takeover: l.takeover, Questbond: QuestbondInstalled(cfg.WoW),
		Feedback: l.fb.allowed && l.fb.code == cfg.Code}
	if s.Feedback {
		s.FeedbackQuestions = len(l.fb.questions)
	}
	c := l.cat
	fresh := l.fresh
	l.mu.Unlock()
	s.Autostart = l.host.Autostart()
	s.Sync = l.host.Sync()
	s.Addons = []AddonStatus{}
	if c != nil {
		s.Release = c.Release
		if s.WoWOk {
			s.Addons = c.Status(cfg.WoW)
		} else {
			for _, a := range c.Addons {
				s.Addons = append(s.Addons, AddonStatus{CatalogAddon: a, State: StMissing})
			}
		}
		for i := range s.Addons {
			s.Addons[i].New = s.Addons[i].State == StMissing && fresh[strings.ToLower(s.Addons[i].Name)]
		}
	}
	return s
}

// seen remembers the addons the window has shown, so they are not "new" at the next start
// (in this run they keep the hint).
func (l *Launcher) seen(addons []AddonStatus) {
	cfg := l.host.Config()
	if cfg.KnownAddons == nil {
		return // the first check sets the baseline
	}
	var add []string
	for _, a := range addons {
		if !containsFold(cfg.KnownAddons, a.Name) {
			add = append(add, a.Name)
		}
	}
	if len(add) > 0 {
		l.host.Update(func(c *Config) { c.KnownAddons = append(c.KnownAddons, add...) })
	}
}

func containsFold(list []string, s string) bool {
	for _, x := range list {
		if strings.EqualFold(x, s) {
			return true
		}
	}
	return false
}

// Handler: GET / (page, ?t=token), GET /api/state, POST /api/action {action, name, on}.
func (l *Launcher) Handler() http.Handler {
	sub, _ := fs.Sub(uiFiles, "ui")
	files := http.FileServer(http.FS(sub))
	mux := http.NewServeMux()
	mux.HandleFunc("/api/state", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		st := l.State()
		l.seen(st.Addons)
		_ = json.NewEncoder(w).Encode(st)
	})
	mux.HandleFunc("/api/action", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "POST", http.StatusMethodNotAllowed)
			return
		}
		var req struct {
			Action string `json:"action"`
			Name   string `json:"name"`
			On     bool   `json:"on"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		if err := l.action(req.Action, req.Name, req.On); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
	l.feedbackRoutes(mux)
	mux.Handle("/", files)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		host, _, _ := net.SplitHostPort(r.Host)
		if host != "127.0.0.1" {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		tok := r.Header.Get("X-Token")
		if strings.HasPrefix(r.URL.Path, "/api/") && tok != l.token {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		if r.URL.Path == "/" && r.URL.Query().Get("t") != l.token {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		if r.URL.Path == "/" {
			l.RefreshSoon()       // the window opens: show new addons without "Check for updates"
			l.CheckFeedbackSoon() // and whether this group may send feedback
		}
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'")
		mux.ServeHTTP(w, r)
	})
}

func (l *Launcher) action(action, name string, on bool) error {
	switch action {
	case "install", "update", "remove":
		if l.catalog().Find(name) == nil {
			return fmt.Errorf("unbekanntes Addon %q", name)
		}
		go l.addonOp(action, name)
	case "update-all":
		go l.addonOp(action, "")
	case "check":
		go l.Check()
	case "sync":
		l.host.SyncNow()
	case "pick-wow":
		go l.host.PickWoW()
	case "change-code":
		go l.host.ChangeCode()
	case "copy-code":
		return l.host.CopyCode()
	case "auto-update":
		l.host.Update(func(c *Config) { c.AutoUpdate = &on })
	case "autostart":
		return l.host.SetAutostart(on)
	case "open-log":
		l.host.OpenLog()
	case "restart":
		if l.appReadyVersion() == "" {
			return errors.New("kein App-Update bereit")
		}
		go l.host.Restart()
	case "dismiss":
		l.set(func() { l.notice = "" })
	case "dismiss-cleaned":
		l.set(func() { l.cleaned = nil })
	case "dismiss-takeover":
		l.set(func() { l.takeover = "" })
	default:
		return fmt.Errorf("unbekannte Aktion %q", action)
	}
	return nil
}

// SetCleaned shows what the cleanup of the old apps removed.
func (l *Launcher) SetCleaned(done []string) { l.set(func() { l.cleaned = done }) }

func (l *Launcher) catalog() *Catalog {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.cat
}

func (l *Launcher) appReadyVersion() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.appReady
}

// Serve listens on 127.0.0.1 (random port, or addr) and returns the page URL.
func (l *Launcher) Serve(addr string) (string, error) {
	if addr == "" {
		addr = "127.0.0.1:0"
	}
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		return "", err
	}
	go func() { _ = http.Serve(ln, l.Handler()) }()
	l.url = fmt.Sprintf("http://%s/?t=%s", ln.Addr().String(), l.token)
	return l.url, nil
}

func (l *Launcher) URL() string { return l.url }
