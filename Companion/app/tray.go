package main

// Tray mode (default): no console window, an icon in the notification area (Windows) or
// menu bar (macOS) with a context menu. First start asks for the group code and, if
// needed, the WoW folder in small native dialogs.

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"fyne.io/systray"
	"github.com/ncruces/zenity"
)

const dlgTitle = "Questbond Launcher"

// askCode shows the code dialog. Returns the normalized code, or ok=false on cancel.
func askCode() (string, bool) {
	text := "Gruppencode eingeben, den dir ein Freund geschickt hat.\n" +
		"Legst du die Gruppe an: „Neuen erzeugen“.\n\n" +
		"Enter the group code a friend sent you, or create a new one."
	for {
		in, err := zenity.Entry(text, zenity.Title(dlgTitle), zenity.OKLabel("Übernehmen"),
			zenity.CancelLabel("Abbrechen"), zenity.ExtraButton("Neuen erzeugen"), zenity.Width(420))
		if errors.Is(err, zenity.ErrExtraButton) {
			code := NewGroupCode()
			copied := CopyToClipboard(code) == nil
			msg := "Neuer Gruppencode / new group code:\n\n" + code + "\n\n"
			if copied {
				msg += "Er ist schon in der Zwischenablage. "
			}
			msg += "Schick ihn nur an deine Freunde aus der Gruppe.\n" +
				"Später wieder: Rechtsklick auf das Symbol → „Gruppencode kopieren“."
			_ = zenity.Info(msg, zenity.Title(dlgTitle), zenity.InfoIcon)
			return code, true
		}
		if err != nil {
			return "", false
		}
		b, perr := ParseGroupCode(in)
		if perr != nil {
			_ = zenity.Error(perr.Error(), zenity.Title(dlgTitle))
			continue
		}
		return formatCode(b), true
	}
}

// askWoW lets the user pick the WoW Forever folder.
func askWoW(explain bool) (string, bool) {
	if explain {
		_ = zenity.Info("WoW Forever wurde nicht automatisch gefunden.\n"+
			"Bitte wähle im nächsten Fenster den Ordner „_forever_“ (oder „World of Warcraft“).\n\n"+
			"WoW Forever was not found. Please pick the _forever_ (or World of Warcraft) folder.",
			zenity.Title(dlgTitle), zenity.InfoIcon)
	}
	for {
		p, err := zenity.SelectFile(zenity.Directory(), zenity.Title("WoW-Forever-Ordner wählen"))
		if err != nil {
			return "", false
		}
		p = NormalizeWoWDir(p)
		if IsWoWDir(p) {
			return p, true
		}
		_ = zenity.Error("Dort gibt es weder WTF noch Interface. Bitte den Ordner „_forever_“ wählen.\n"+
			"(No WTF or Interface folder there.)", zenity.Title(dlgTitle))
	}
}

type tray struct {
	path     string
	logPath  string
	log      *RotatingLog
	every    time.Duration
	lastSum  string
	launcher *Launcher
	oldAuto  []string // old autostart entries removed at start (reported with the cleanup)

	mu     sync.Mutex
	cfg    Config
	status SyncStatus

	syncNow chan struct{}
	updNow  chan struct{}
	reload  chan struct{}
	dialog  atomic.Bool

	mOpen, mUp, mFetch, mFriends, mErr, mNews, mApp  *systray.MenuItem
	mSync, mUpd, mCopy, mCode, mWoW, mLog, mAuto, mQ *systray.MenuItem
}

func trayMain(path string, cfg Config, every time.Duration, api string) {
	dir := filepath.Dir(path)
	_ = os.MkdirAll(dir, 0o700)
	logPath := filepath.Join(dir, "companion.log")
	lg, err := OpenLog(logPath, maxLog)
	if err != nil {
		lg = &RotatingLog{} // writes fail silently
	}
	defer lg.Close()
	if !SingleInstance(dir) {
		lg.Printf("läuft bereits, zweiter Start beendet sich")
		return
	}
	// A new version downloaded last time: swap it in and start it instead of this one.
	if exe, err := os.Executable(); err == nil {
		if swapped, err := ApplyPendingApp(exe); err != nil {
			lg.Printf("%v", err)
		} else if swapped {
			lg.Printf("App aktualisiert, starte neu")
			ReleaseInstance()
			if err := exec.Command(exe, os.Args[1:]...).Start(); err != nil {
				lg.Printf("Neustart fehlgeschlagen: %v", err)
			}
			return
		}
	}
	lg.Printf("Start %s, Konfiguration %s", Version, path)

	if _, err := ParseGroupCode(cfg.Code); err != nil {
		code, ok := askCode()
		if !ok {
			lg.Printf("kein Gruppencode eingegeben, Ende")
			return
		}
		cfg.Code = code
	}
	if !IsWoWDir(cfg.WoW) {
		cfg.WoW = FindWoW()
		if cfg.WoW == "" {
			p, ok := askWoW(true)
			if !ok {
				lg.Printf("kein WoW-Ordner gewählt, Ende")
				return
			}
			cfg.WoW = p
		}
	}
	if cfg.Autostart == nil {
		on := true // default: start with Windows / at login
		cfg.Autostart = &on
	}
	oldAuto := RemoveOldAutostart() // before SetAutostart, which would remove them silently
	if exe, err := os.Executable(); err == nil {
		if err := SetAutostart(*cfg.Autostart, exe); err != nil {
			lg.Printf("Autostart: %v", err)
		}
	}
	if err := saveConfig(path, cfg); err != nil {
		lg.Printf("Konfiguration nicht gespeichert: %v", err)
	}
	lg.Printf("WoW: %s", cfg.WoW)

	t := &tray{path: path, logPath: logPath, log: lg, every: every, cfg: cfg,
		syncNow: make(chan struct{}, 1), updNow: make(chan struct{}, 1), reload: make(chan struct{}, 1), oldAuto: oldAuto}
	exe, _ := os.Executable()
	t.launcher = NewLauncher(t, api, exe, func(s string) { lg.Printf("%s", s) })
	if _, err := t.launcher.Serve(""); err != nil {
		lg.Printf("Fenster-Server: %v", err)
	}
	systray.Run(t.onReady, func() { lg.Printf("beendet") })
}

func (t *tray) config() Config {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.cfg
}

func (t *tray) update(f func(c *Config)) {
	t.mu.Lock()
	f(&t.cfg)
	c := t.cfg
	t.mu.Unlock()
	if err := saveConfig(t.path, c); err != nil {
		t.log.Printf("Konfiguration nicht gespeichert: %v", err)
	}
}

// ---- Host (what the launcher window can do) ----

func (t *tray) Config() Config           { return t.config() }
func (t *tray) Update(f func(c *Config)) { t.update(f) }
func (t *tray) Autostart() bool          { return AutostartEnabled() }
func (t *tray) OpenLog()                 { _ = OpenFile(t.logPath) }
func (t *tray) Notify(msg string)        { _ = zenity.Notify(msg, zenity.Title(dlgTitle)) }

func (t *tray) Sync() SyncStatus {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.status
}

func (t *tray) SyncNow() {
	select {
	case t.syncNow <- struct{}{}:
	default:
	}
}

func (t *tray) PickWoW() {
	t.withDialogWait(func() {
		p, ok := askWoW(false)
		if !ok {
			return
		}
		t.update(func(c *Config) { c.WoW = p })
		t.log.Printf("WoW-Ordner: %s", p)
		t.reload <- struct{}{}
	})
}

func (t *tray) ChangeCode() {
	t.withDialogWait(func() {
		code, ok := askCode()
		if !ok || code == t.config().Code {
			return
		}
		t.update(func(c *Config) { c.Code = code })
		t.log.Printf("Gruppencode geändert")
		t.reload <- struct{}{}
	})
}

func (t *tray) CopyCode() error {
	err := CopyToClipboard(t.config().Code)
	if err != nil {
		t.log.Printf("Zwischenablage: %v", err)
	}
	return err
}

func (t *tray) SetAutostart(on bool) error {
	exe, _ := os.Executable()
	if err := SetAutostart(on, exe); err != nil {
		t.log.Printf("Autostart: %v", err)
		return err
	}
	if t.mAuto != nil {
		if on {
			t.mAuto.Check()
		} else {
			t.mAuto.Uncheck()
		}
	}
	t.update(func(c *Config) { c.Autostart = &on })
	t.log.Printf("Autostart: %v", on)
	return nil
}

// Restart starts the app again (the new version waiting as <exe>.new is swapped in then).
func (t *tray) Restart() {
	exe, err := os.Executable()
	if err != nil {
		return
	}
	t.log.Printf("Neustart für das App-Update")
	ReleaseInstance()
	if err := exec.Command(exe).Start(); err != nil {
		t.log.Printf("Neustart fehlgeschlagen: %v", err)
		return
	}
	systray.Quit()
}

func (t *tray) openWindow() {
	if u := t.launcher.URL(); u != "" {
		OpenWindow(u, filepath.Dir(t.path))
	}
}

func (t *tray) onReady() {
	systray.SetIcon(TrayIcon())
	systray.SetTooltip(dlgTitle)
	systray.SetOnTapped(t.openWindow) // click on the icon opens the window
	t.mOpen = systray.AddMenuItem("Launcher öffnen", "")
	systray.AddSeparator()
	t.mUp = systray.AddMenuItem("Zuletzt hochgeladen: –", "")
	t.mFetch = systray.AddMenuItem("Zuletzt geholt: –", "")
	t.mFriends = systray.AddMenuItem("Freunde: –", "")
	t.mErr = systray.AddMenuItem("", "")
	t.mNews = systray.AddMenuItem("Neue Version installiert, /reload im Spiel", "")
	t.mApp = systray.AddMenuItem("", "")
	for _, m := range []*systray.MenuItem{t.mUp, t.mFetch, t.mFriends, t.mErr, t.mNews, t.mApp} {
		m.Disable()
	}
	t.mErr.Hide()
	t.mNews.Hide()
	t.mApp.Hide()
	systray.AddSeparator()
	t.mSync = systray.AddMenuItem("Jetzt abgleichen", "")
	t.mUpd = systray.AddMenuItem("Addons jetzt aktualisieren", "")
	t.mCopy = systray.AddMenuItem("Gruppencode kopieren", "")
	t.mCode = systray.AddMenuItem("Gruppencode eingeben …", "")
	t.mWoW = systray.AddMenuItem("WoW-Ordner wählen …", "")
	t.mLog = systray.AddMenuItem("Protokoll öffnen", "")
	systray.AddSeparator()
	t.mAuto = systray.AddMenuItemCheckbox(autostartLabel, "", AutostartEnabled())
	systray.AddSeparator()
	t.mQ = systray.AddMenuItem("Beenden", "")
	go t.clicks()
	go t.loop()
	if c := t.config(); c.KnownAddons == nil && !c.AddonsInit {
		t.openWindow() // first start: the user picks the addons to install
	}
}

// withDialogWait runs f unless another dialog is open (at most one dialog at a time).
func (t *tray) withDialogWait(f func()) {
	if !t.dialog.CompareAndSwap(false, true) {
		return
	}
	defer t.dialog.Store(false)
	f()
}

func (t *tray) clicks() {
	for {
		select {
		case <-t.mOpen.ClickedCh:
			t.openWindow()
		case <-t.mSync.ClickedCh:
			t.SyncNow()
		case <-t.mUpd.ClickedCh:
			select {
			case t.updNow <- struct{}{}:
			default:
			}
		case <-t.mCopy.ClickedCh:
			if t.CopyCode() == nil {
				t.Notify("Gruppencode in die Zwischenablage kopiert.")
			}
		case <-t.mCode.ClickedCh:
			go t.ChangeCode()
		case <-t.mWoW.ClickedCh:
			go t.PickWoW()
		case <-t.mLog.ClickedCh:
			t.OpenLog()
		case <-t.mAuto.ClickedCh:
			_ = t.SetAutostart(!t.mAuto.Checked())
		case <-t.mQ.ClickedCh:
			systray.Quit()
			return
		}
	}
}

func (t *tray) newEngine() *Engine {
	c := t.config()
	g, err := NewGroup(c.Code)
	if err != nil { // cannot happen: codes are checked before they are stored
		t.log.Printf("Gruppencode: %v", err)
		g, _ = NewGroup(NewGroupCode())
	}
	e := NewEngine(c.Server, c.WoW, g)
	e.Log = func(s string) { t.log.Printf("%s", s) }
	e.SavedVariablesChanged(0)
	return e
}

const updateEvery = 30 * time.Minute

// catalogEvery: how often the catalog alone is fetched, so new addons appear in the window
// (marked "new", one notification) without a click on "Check for updates".
const catalogEvery = 5 * time.Minute

// cleanupOld removes what is left of Hearthbound / GruppenStand (cleanup.go) and tells the
// window. The old exe stays where it is; the window says so.
func (t *tray) cleanupOld() {
	done := append(t.oldAuto, CleanupOld(t.config().WoW, t.path)...)
	t.oldAuto = nil
	if len(done) == 0 {
		return
	}
	for _, d := range done {
		t.log.Printf("Altes Hearthbound/GruppenStand entfernt: %s", d)
	}
	t.launcher.SetCleaned(done)
}

// checkUpdates: newest release, addon auto-update, app download; updates the menu.
func (t *tray) checkUpdates(manual bool) {
	done := t.launcher.Check()
	st := t.launcher.State()
	if len(done) > 0 || st.News {
		t.mNews.Show()
	}
	if st.AppReady != "" {
		t.mApp.SetTitle("Launcher " + st.AppReady + " bereit (Fenster: Jetzt neu starten)")
		t.mApp.Show()
	}
	if manual && len(done) == 0 {
		msg := "Addons sind aktuell (" + st.Release + ")."
		if st.CatErr != "" {
			msg = "Update-Prüfung fehlgeschlagen: " + st.CatErr
		}
		t.Notify(msg)
	}
}

func (t *tray) loop() {
	defer func() {
		if r := recover(); r != nil {
			t.log.Printf("Absturz: %v", r)
			systray.Quit()
		}
	}()
	t.checkUpdates(false) // updates installed addons only (Questbond replaces Hearthbound)
	nextUpd := time.Now().Add(updateEvery)
	e := t.newEngine()
	next := t.cycle(e)
	t.cleanupOld() // after the first sync: the SavedVariables have been taken over
	tick := time.NewTicker(3 * time.Second)
	defer tick.Stop()
	catTick := time.NewTicker(catalogEvery)
	defer catTick.Stop()
	for {
		select {
		case <-catTick.C:
			t.launcher.Refresh()
		case <-t.syncNow:
			next = t.cycle(e)
		case <-t.updNow:
			t.checkUpdates(true)
			nextUpd = time.Now().Add(updateEvery)
		case <-t.reload:
			t.checkUpdates(false) // the WoW folder may have changed
			e = t.newEngine()
			next = t.cycle(e)
		case <-tick.C:
			if time.Now().After(nextUpd) {
				t.checkUpdates(false)
				nextUpd = time.Now().Add(updateEvery)
			}
			changed := e.SavedVariablesChanged(2 * time.Second)
			if changed {
				t.log.Printf("SavedVariables geändert (Logout oder /reload)")
			}
			if changed || time.Now().After(next) {
				next = t.cycle(e)
			}
		}
	}
}

// cycle syncs once, updates the menu and returns when the next regular sync is due.
// Without Questbond there is no sync; the window offers to install it.
func (t *tray) cycle(e *Engine) time.Time {
	err := e.Cycle()
	next := time.Now().Add(t.every)
	noQB := errors.Is(err, ErrNoQuestbond)
	if noQB {
		if t.lastSum != "noqb" {
			t.log.Printf("Questbond nicht installiert: kein Abgleich")
			t.lastSum = "noqb"
		}
	} else if err != nil {
		t.log.Printf("Abgleich fehlgeschlagen: %v", err)
		next = time.Now().Add(min(t.every, time.Minute))
	}
	if err == nil {
		// One line when something visible changed, so the log stays small.
		sum := fmt.Sprintf("Abgleich ok. Eigene: %s. Freunde: %s.", list(e.Own), list(e.Friends))
		if sum != t.lastSum {
			t.log.Printf("%s", sum)
			t.lastSum = sum
		}
	}
	t.mu.Lock()
	t.status = SyncStatus{LastUp: e.LastUp, LastSync: e.LastSync, Own: append([]string(nil), e.Own...),
		Friends: append([]string(nil), e.Friends...), Err: e.LastErr, NoQuestbond: noQB}
	t.mu.Unlock()
	t.render(e, noQB)
	return next
}

func when(ts time.Time) string {
	if ts.IsZero() {
		return "–"
	}
	if y, m, d := ts.Date(); time.Now().Year() == y && time.Now().Month() == m && time.Now().Day() == d {
		return ts.Format("15:04")
	}
	return ts.Format("02.01. 15:04")
}

func friendsLine(names []string) string {
	if len(names) == 0 {
		return "Freunde: keine"
	}
	shown := names
	if len(shown) > 3 {
		shown = shown[:3]
	}
	s := fmt.Sprintf("Freunde: %d (%s", len(names), strings.Join(shown, ", "))
	if len(names) > 3 {
		s += ", …"
	}
	return s + ")"
}

func (t *tray) render(e *Engine, noQB bool) {
	if noQB {
		t.mUp.Hide()
		t.mFetch.Hide()
		t.mErr.Hide()
		t.mSync.Disable()
		t.mFriends.SetTitle("Questbond installieren, um mit Freunden abzugleichen")
		systray.SetTooltip("Questbond Launcher – Questbond nicht installiert")
		return
	}
	t.mUp.Show()
	t.mFetch.Show()
	t.mSync.Enable()
	t.mUp.SetTitle("Zuletzt hochgeladen: " + when(e.LastUp))
	t.mFetch.SetTitle("Zuletzt geholt: " + when(e.LastSync))
	t.mFriends.SetTitle(friendsLine(e.Friends))
	tip := fmt.Sprintf("Questbond – %d Freunde, geholt %s", len(e.Friends), when(e.LastSync))
	if e.LastErr != "" {
		msg := e.LastErr
		if len(msg) > 70 {
			msg = msg[:70] + "…"
		}
		t.mErr.SetTitle("Fehler: " + msg)
		t.mErr.Show()
		tip = "Questbond – Fehler beim Abgleich"
	} else {
		t.mErr.Hide()
	}
	systray.SetTooltip(tip)
}
