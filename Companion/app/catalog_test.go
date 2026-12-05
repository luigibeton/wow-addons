package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func sha(b []byte) string { s := sha256.Sum256(b); return hex.EncodeToString(s[:]) }

// withCatalog adds addons.json for the given addons (zip already in f.files).
func withCatalog(f *fakeRelease, addons map[string]string) {
	c := Catalog{Release: f.tag, LauncherVersion: f.launcherVersion}
	for name, ver := range addons {
		z := f.files[name+".zip"]
		c.Addons = append(c.Addons, CatalogAddon{Name: name, Title: name, Notes: name + " notes", NotesDE: name + " Notizen",
			Version: ver, Changelog: "# " + name + " " + ver, File: name + ".zip", SHA256: sha(z), Size: int64(len(z))})
	}
	b, _ := json.Marshal(c)
	f.files["addons.json"] = b
}

func release(t *testing.T, files map[string][]byte, versions map[string]string) (*fakeRelease, *httptest.Server) {
	f := &fakeRelease{tag: "v0.7.0", hits: map[string]int{}, files: files, sums: map[string]string{}}
	withCatalog(f, versions)
	return f, f.server(t)
}

func load(t *testing.T, u *Updater) *Catalog {
	t.Helper()
	r, err := u.Latest()
	if err != nil {
		t.Fatal(err)
	}
	c, err := u.Catalog(r)
	if err != nil {
		t.Fatal(err)
	}
	return c
}

func states(c *Catalog, wow string) string {
	var out []string
	for _, s := range c.Status(wow) {
		out = append(out, s.Name+"="+s.State)
	}
	return strings.Join(out, " ")
}

func TestCatalogInstallUpdateRemove(t *testing.T) {
	wow, addons := mkWoW(t)
	os.MkdirAll(filepath.Join(addons, "Questie"), 0o755)
	os.WriteFile(filepath.Join(addons, "Questie", "x.lua"), []byte("keep"), 0o644)
	os.MkdirAll(filepath.Join(addons, "QuestbondData"), 0o755)
	os.WriteFile(filepath.Join(addons, "QuestbondData", "Data.lua"), []byte("data"), 0o644)

	f, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.6.0")}, map[string]string{"Questbond": "0.6.0"})
	u := NewUpdater(ts.URL+"/latest", wow, "")
	c := load(t, u)
	if got := states(c, wow); got != "Questbond=missing" {
		t.Fatal(got)
	}
	// First start installs everything.
	done, err := u.AutoUpdate(c, true)
	if err != nil || len(done) != 1 || done[0] != "Questbond 0.6.0" {
		t.Fatalf("%v %v", done, err)
	}
	if got := states(c, wow); got != "Questbond=current" {
		t.Fatal(got)
	}
	if read(filepath.Join(addons, "Questie", "x.lua")) != "keep" || read(filepath.Join(addons, "QuestbondData", "Data.lua")) != "data" {
		t.Fatal("touched a foreign folder")
	}
	if e, _ := os.ReadDir(filepath.Join(wow, "Interface", ".questbond-update")); len(e) != 0 {
		t.Fatalf("temp left over: %v", e)
	}
	// Nothing new: no download.
	before := f.hits["/dl/Questbond.zip"]
	if done, _ := u.AutoUpdate(load(t, u), false); len(done) != 0 || f.hits["/dl/Questbond.zip"] != before {
		t.Fatal("downloaded again")
	}
	// New version + a second addon: Questbond updated (stale file gone), TankList not
	// installed by an auto-update after the first start.
	os.WriteFile(filepath.Join(addons, "Questbond", "Old.lua"), []byte("old"), 0o644)
	f.files["Questbond.zip"] = addonZip("Questbond", "0.7.0")
	f.files["TankList.zip"] = addonZip("TankList", "1.1.0")
	withCatalog(f, map[string]string{"Questbond": "0.7.0", "TankList": "1.1.0"})
	c = load(t, u)
	if got := states(c, wow); !strings.Contains(got, "Questbond=update") || !strings.Contains(got, "TankList=missing") {
		t.Fatal(got)
	}
	done, err = u.AutoUpdate(c, false)
	if err != nil || len(done) != 1 || done[0] != "Questbond 0.7.0" {
		t.Fatalf("%v %v", done, err)
	}
	if _, err := os.Stat(filepath.Join(addons, "Questbond", "Old.lua")); err == nil {
		t.Fatal("old file kept")
	}
	// Explicit install, then remove: stays removed.
	if v, err := u.Install(c, "TankList"); err != nil || v != "1.1.0" {
		t.Fatalf("%v %v", v, err)
	}
	if err := u.Remove(c, "TankList"); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(addons, "TankList")); err == nil {
		t.Fatal("not removed")
	}
	if done, _ := u.AutoUpdate(c, false); len(done) != 0 {
		t.Fatal("removed addon came back")
	}
	if err := u.Remove(c, "Questie"); err == nil {
		t.Fatal("removed a folder outside the catalog")
	}
}

func TestCatalogLeavesDevAndNewer(t *testing.T) {
	wow, addons := mkWoW(t)
	_, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0"), "TankList.zip": addonZip("TankList", "1.1.0")},
		map[string]string{"Questbond": "0.7.0", "TankList": "1.1.0"})
	os.MkdirAll(filepath.Join(addons, "Questbond", ".git"), 0o755)
	os.WriteFile(filepath.Join(addons, "Questbond", "Questbond.toc"), []byte("## Version: 0.1.0\n"), 0o644)
	os.MkdirAll(filepath.Join(addons, "TankList"), 0o755)
	os.WriteFile(filepath.Join(addons, "TankList", "TankList.toc"), []byte("## Version: 1.2.0\n"), 0o644)
	u := NewUpdater(ts.URL+"/latest", wow, "")
	c := load(t, u)
	if got := states(c, wow); !strings.Contains(got, "Questbond=dev") || !strings.Contains(got, "TankList=newer") {
		t.Fatal(got)
	}
	if done, _ := u.AutoUpdate(c, true); len(done) != 0 {
		t.Fatalf("touched: %v", done)
	}
	if _, err := u.Install(c, "Questbond"); err == nil {
		t.Fatal("installed over a dev checkout")
	}
	if err := u.Remove(c, "Questbond"); err == nil {
		t.Fatal("removed a dev checkout")
	}
	if !strings.Contains(read(filepath.Join(addons, "Questbond", "Questbond.toc")), "0.1.0") {
		t.Fatal("dev checkout changed")
	}
}

func TestCatalogRefuses(t *testing.T) {
	wow, addons := mkWoW(t)
	// Catalog and SHA256SUMS disagree.
	f, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0")}, map[string]string{"Questbond": "0.7.0"})
	u := NewUpdater(ts.URL+"/latest", wow, "")
	f.sums["Questbond.zip"] = strings.Repeat("1", 64)
	if r, _ := u.Latest(); r != nil {
		if _, err := u.Catalog(r); err == nil {
			t.Fatal("accepted a catalog that does not match SHA256SUMS")
		}
	}
	delete(f.sums, "Questbond.zip")
	// Name that would leave AddOns.
	f.files["addons.json"] = []byte(`{"addons":[{"name":"../evil","file":"Questbond.zip","sha256":"` + sha(f.files["Questbond.zip"]) + `"}]}`)
	if r, _ := u.Latest(); r != nil {
		if _, err := u.Catalog(r); err == nil {
			t.Fatal("accepted ../evil")
		}
	}
	// Zip reaching into another folder.
	f.files["Questbond.zip"] = mkzip(map[string]string{"Questbond/Questbond.toc": "## Version: 0.7.0\n", "Questie/evil.lua": "x"})
	withCatalog(f, map[string]string{"Questbond": "0.7.0"})
	c := load(t, u)
	if _, err := u.Install(c, "Questbond"); err == nil {
		t.Fatal("installed a zip with a foreign folder")
	}
	for _, d := range []string{"Questie", "Questbond"} {
		if _, err := os.Stat(filepath.Join(addons, d)); err == nil {
			t.Fatal("wrote " + d)
		}
	}
}

func TestCatalogWithoutAddonsJSON(t *testing.T) {
	wow, _ := mkWoW(t)
	f := &fakeRelease{tag: "v0.6.0", hits: map[string]int{}, files: map[string][]byte{
		"Questbond.zip": addonZip("Questbond", "0.6.0"), "TankList.zip": addonZip("TankList", "1.1.0")}}
	ts := f.server(t)
	u := NewUpdater(ts.URL+"/latest", wow, "")
	c := load(t, u)
	if got := states(c, wow); !strings.Contains(got, "Questbond=missing") || c.Find("TankList").Version != "1.1.0" {
		t.Fatal(got)
	}
	if done, err := u.AutoUpdate(c, true); err != nil || len(done) != 2 {
		t.Fatalf("%v %v", done, err)
	}
}

// ---- launcher API ----

type fakeHost struct {
	cfg   Config
	auto  bool
	syncs int
	notes []string
}

func (h *fakeHost) Config() Config           { return h.cfg }
func (h *fakeHost) Update(f func(c *Config)) { f(&h.cfg) }
func (h *fakeHost) Sync() SyncStatus {
	return SyncStatus{Own: []string{"Luigi Beton"}, Friends: []string{"Schoten Oliver"}}
}
func (h *fakeHost) SyncNow()                   { h.syncs++ }
func (h *fakeHost) PickWoW()                   {}
func (h *fakeHost) ChangeCode()                {}
func (h *fakeHost) CopyCode() error            { return nil }
func (h *fakeHost) SetAutostart(on bool) error { h.auto = on; return nil }
func (h *fakeHost) Autostart() bool            { return h.auto }
func (h *fakeHost) OpenLog()                   {}
func (h *fakeHost) Restart()                   {}
func (h *fakeHost) Notify(msg string)          { h.notes = append(h.notes, msg) }

func TestLauncherAPI(t *testing.T) {
	wow, addons := mkWoW(t)
	_, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0"), "TankList.zip": addonZip("TankList", "1.1.0")},
		map[string]string{"Questbond": "0.7.0", "TankList": "1.1.0"})
	off := false
	h := &fakeHost{cfg: Config{WoW: wow, Code: "GS-ABCD-EFGH-IJKL", AutoUpdate: &off, KnownAddons: []string{"Questbond", "TankList"}}}
	l := NewLauncher(h, ts.URL+"/latest", "", func(string) {})
	l.Check() // auto-update off: nothing installed
	srv := httptest.NewServer(l.Handler())
	defer srv.Close()
	port := strings.TrimPrefix(srv.URL, "http://127.0.0.1:")

	do := func(method, path, tok, host, body string) (*http.Response, string) {
		req, _ := http.NewRequest(method, srv.URL+path, strings.NewReader(body))
		if tok != "" {
			req.Header.Set("X-Token", tok)
		}
		if host != "" {
			req.Host = host
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		b := make([]byte, 1<<20)
		n, _ := resp.Body.Read(b)
		resp.Body.Close()
		return resp, string(b[:n])
	}
	if r, _ := do("GET", "/api/state", "", "", ""); r.StatusCode != 403 {
		t.Fatal("state without token")
	}
	if r, _ := do("GET", "/api/state", l.token, "evil.example:"+port, ""); r.StatusCode != 403 {
		t.Fatal("foreign Host accepted (DNS rebinding)")
	}
	if r, _ := do("GET", "/?t=wrong", "", "", ""); r.StatusCode != 403 {
		t.Fatal("page without token")
	}
	if r, body := do("GET", "/?t="+l.token, "", "", ""); r.StatusCode != 200 || !strings.Contains(body, "Questbond Launcher") {
		t.Fatal("page")
	}
	r, body := do("GET", "/api/state", l.token, "", "")
	var st launcherState
	if r.StatusCode != 200 || json.Unmarshal([]byte(body), &st) != nil {
		t.Fatal(body)
	}
	if st.Release != "v0.7.0" || len(st.Addons) != 2 || st.Addons[0].State != StMissing || st.Code != "GS-ABCD••••••••••" || st.AutoUpdate {
		t.Fatalf("%+v", st)
	}
	if r, _ := do("POST", "/api/action", l.token, "", `{"action":"install","name":"Questie"}`); r.StatusCode != 400 {
		t.Fatal("install outside the catalog accepted")
	}
	if r, _ := do("POST", "/api/action", l.token, "", `{"action":"install","name":"TankList"}`); r.StatusCode != 204 {
		t.Fatal("install")
	}
	waitFor(t, func() bool {
		_, err := os.Stat(filepath.Join(addons, "TankList", "TankList.toc"))
		return err == nil && l.State().Busy == ""
	})
	if s := l.State(); !s.News || !strings.HasPrefix(s.Notice, "installed:TankList 1.1.0") {
		t.Fatalf("%+v", s)
	}
	do("POST", "/api/action", l.token, "", `{"action":"auto-update","on":true}`)
	do("POST", "/api/action", l.token, "", `{"action":"autostart","on":true}`)
	do("POST", "/api/action", l.token, "", `{"action":"sync"}`)
	if !h.cfg.autoUpdate() || !h.auto || h.syncs != 1 {
		t.Fatal("settings")
	}
	if r, _ := do("POST", "/api/action", l.token, "", `{"action":"restart"}`); r.StatusCode != 400 {
		t.Fatal("restart without an app update")
	}
	do("POST", "/api/action", l.token, "", `{"action":"remove","name":"TankList"}`)
	waitFor(t, func() bool {
		_, err := os.Stat(filepath.Join(addons, "TankList"))
		return os.IsNotExist(err) && l.State().Busy == ""
	})
}

// Owner 05.12.: addons are only installed after a click, also at the very first start and
// with auto-update enabled by default. New catalog addons show up as "new".
func TestLauncherFirstStartInstallsNothing(t *testing.T) {
	wow, addons := mkWoW(t)
	f, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0"), "TankList.zip": addonZip("TankList", "1.1.0")},
		map[string]string{"Questbond": "0.7.0", "TankList": "1.1.0"})
	h := &fakeHost{cfg: Config{WoW: wow}}
	l := NewLauncher(h, ts.URL+"/latest", "", func(string) {})
	if done := l.Check(); len(done) != 0 {
		t.Fatalf("installed by itself: %v", done)
	}
	if e, _ := os.ReadDir(addons); len(e) != 0 {
		t.Fatalf("AddOns not empty: %v", e)
	}
	st := l.State()
	if st.Questbond || !st.AutoUpdate || st.Takeover != "" || len(st.Addons) != 2 {
		t.Fatalf("%+v", st)
	}
	for _, a := range st.Addons {
		if a.State != StMissing || a.New {
			t.Fatalf("first catalog: %+v", a)
		}
	}
	if strings.Join(h.cfg.KnownAddons, ",") != "Questbond,TankList" && strings.Join(h.cfg.KnownAddons, ",") != "TankList,Questbond" {
		t.Fatalf("baseline %v", h.cfg.KnownAddons)
	}
	// Click on "Install": now it is there, and the sync is started.
	l.addonOp("install", "Questbond")
	if _, err := os.Stat(filepath.Join(addons, "Questbond", "Questbond.toc")); err != nil || h.syncs != 1 || !l.State().Questbond {
		t.Fatalf("install: %v syncs=%d", err, h.syncs)
	}
	// Auto-update: only what is installed. A new catalog addon (Poker) is "new", not installed.
	f.files["Questbond.zip"] = addonZip("Questbond", "0.8.0")
	f.files["Poker.zip"] = addonZip("Poker", "0.1.0")
	withCatalog(f, map[string]string{"Questbond": "0.8.0", "TankList": "1.1.0", "Poker": "0.1.0"})
	if done := l.Check(); len(done) != 1 || done[0] != "Questbond 0.8.0" {
		t.Fatalf("%v", done)
	}
	for _, a := range []string{"TankList", "Poker"} {
		if _, err := os.Stat(filepath.Join(addons, a)); err == nil {
			t.Fatalf("%s installed by itself", a)
		}
	}
	news := map[string]bool{}
	for _, a := range l.State().Addons {
		news[a.Name] = a.New
	}
	if !news["Poker"] || news["TankList"] || news["Questbond"] {
		t.Fatalf("new: %v", news)
	}
	// The window showed it: known from now on, the hint stays for this run.
	l.seen(l.State().Addons)
	if !containsFold(h.cfg.KnownAddons, "Poker") || !news["Poker"] {
		t.Fatal(h.cfg.KnownAddons)
	}
	l2 := NewLauncher(h, ts.URL+"/latest", "", func(string) {})
	l2.Check()
	for _, a := range l2.State().Addons {
		if a.New {
			t.Fatalf("still new after a restart: %+v", a)
		}
	}
	// "Update all" never installs a missing addon.
	f.files["Questbond.zip"] = addonZip("Questbond", "0.9.0")
	withCatalog(f, map[string]string{"Questbond": "0.9.0", "TankList": "1.1.0", "Poker": "0.1.0"})
	off := false
	h.cfg.AutoUpdate = &off
	l2.Check()
	l2.addonOp("update-all", "")
	if got := states(l2.catalog(), wow); !strings.Contains(got, "Questbond=current") || !strings.Contains(got, "Poker=missing") || !strings.Contains(got, "TankList=missing") {
		t.Fatal(got)
	}
}

func TestLauncherReleaseUpdates(t *testing.T) {
	wow, addons := mkWoW(t)
	dir := filepath.Join(addons, "Questbond")
	if err := os.Mkdir(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	toc := filepath.Join(dir, "Questbond.toc")
	if err := os.WriteFile(toc, []byte("## Version: 1.0.0\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	const asset = "QuestbondLauncher.exe"
	f := &fakeRelease{
		tag:             "v50.0.0",
		launcherVersion: Version,
		files: map[string][]byte{
			"Questbond.zip": addonZip("Questbond", "1.1.0"),
			"TankList.zip":  addonZip("TankList", "1.0.0"),
			asset:           []byte("running binary"),
		},
		hits: map[string]int{},
	}
	versions := map[string]string{"Questbond": "1.1.0", "TankList": "1.0.0"}
	withCatalog(f, versions)
	ts := f.server(t)
	exe := filepath.Join(t.TempDir(), asset)
	l := NewLauncher(&fakeHost{cfg: Config{WoW: wow}}, ts.URL+"/latest", exe, func(s string) { t.Log(s) })
	l.appOS = "windows" // exercise the Windows update path on every CI platform

	if done := l.Check(); len(done) != 1 || done[0] != "Questbond 1.1.0" {
		t.Fatalf("addon-only release installed: %v", done)
	}
	st := l.State()
	status := make(map[string]string)
	for _, addon := range st.Addons {
		status[addon.Name] = addon.State
	}
	if st.Release != f.tag || status["Questbond"] != StCurrent || status["TankList"] != StMissing || st.AppReady != "" {
		t.Fatalf("addon-only release: %+v", st)
	}
	if f.hits["/dl/"+asset] != 0 || f.hits["/dl/TankList.zip"] != 0 || f.hits["/dl/Questbond.zip"] != 1 {
		t.Fatalf("addon-only release downloads: %v", f.hits)
	}
	if got := tocVersion([]byte(read(toc))); got != "1.1.0" {
		t.Fatalf("addon version after automatic update: %q", got)
	}

	f.tag = "v51.0.0"
	f.launcherVersion = "40.0.0"
	f.files[asset] = []byte("new launcher binary")
	withCatalog(f, versions)
	l.Check()
	l.Check() // cached release, same staged launcher
	st = l.State()
	if st.Release != f.tag || st.AppReady != f.launcherVersion || f.hits["/dl/"+asset] != 1 ||
		read(pendingPath(exe)) != string(f.files[asset]) || read(pendingPath(exe)+".ver") != f.launcherVersion {
		t.Fatalf("launcher update: %+v, downloads: %v", st, f.hits)
	}
}

// Hearthbound / GruppenStand installed: Questbond is wanted and installed by itself (also with
// auto-update off), the window explains it. Not for a foreign addon of that name.
func TestLauncherTakeover(t *testing.T) {
	for _, c := range []struct {
		old, toc string
		want     bool
	}{
		{"Hearthbound", "## Title: Hearthbound\n## Author: Bibi\n", true},
		{"GruppenStand", "## Title: |cff7fb8d8GruppenStand|r\n", true},
		{"Hearthbound", "## Title: Hearthbound Reloaded\n## Author: Someone\n", false},
	} {
		wow, addons := mkWoW(t)
		mkAddon(t, addons, c.old, c.toc)
		_, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0"), "TankList.zip": addonZip("TankList", "1.1.0")},
			map[string]string{"Questbond": "0.7.0", "TankList": "1.1.0"})
		off := false
		h := &fakeHost{cfg: Config{WoW: wow, AutoUpdate: &off}}
		l := NewLauncher(h, ts.URL+"/latest", "", func(string) {})
		done := l.Check()
		st := l.State()
		if !c.want {
			if len(done) != 0 || st.Takeover != "" || st.Questbond {
				t.Fatalf("%s: foreign addon taken over: %v", c.toc, done)
			}
			continue
		}
		if len(done) != 1 || done[0] != "Questbond 0.7.0" || st.Takeover != c.old || !st.Questbond || h.syncs != 1 {
			t.Fatalf("%s: %v %+v", c.old, done, st)
		}
		if _, err := os.Stat(filepath.Join(addons, "TankList")); err == nil {
			t.Fatal("TankList installed by the takeover")
		}
		// The cleanup removes the old addon now; no second takeover after a removal.
		CleanupOldFiles(wow, filepath.Join(t.TempDir(), "config.json"))
		if OldQuestbond(wow) != "" {
			t.Fatal("old addon still there")
		}
		l.addonOp("remove", "Questbond")
		l.Check()
		if l.State().Questbond {
			t.Fatal("Questbond came back after a removal")
		}
		l.action("dismiss-takeover", "", false)
		if l.State().Takeover != "" {
			t.Fatal("dismiss")
		}
	}
}

// The sync only runs with Questbond installed; removing Questbond also removes QuestbondData.
func TestSyncNeedsQuestbond(t *testing.T) {
	wow, addons := mkWoW(t)
	g, err := NewGroup(NewGroupCode())
	if err != nil {
		t.Fatal(err)
	}
	hits := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { hits++; w.Write([]byte(`{"chars":{}}`)) }))
	defer srv.Close()
	e := NewEngine(srv.URL, wow, g)
	if err := e.Cycle(); err != ErrNoQuestbond || hits != 0 {
		t.Fatalf("%v hits=%d", err, hits)
	}
	if _, err := os.Stat(filepath.Join(addons, "QuestbondData")); err == nil {
		t.Fatal("QuestbondData written without Questbond")
	}
	_, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0")}, map[string]string{"Questbond": "0.7.0"})
	u := NewUpdater(ts.URL+"/latest", wow, "")
	c := load(t, u)
	if _, err := u.Install(c, "Questbond"); err != nil {
		t.Fatal(err)
	}
	if err := e.Cycle(); err != nil || hits == 0 {
		t.Fatalf("%v hits=%d", err, hits)
	}
	if _, err := os.Stat(filepath.Join(addons, "QuestbondData", "Data.lua")); err != nil {
		t.Fatal("QuestbondData not written")
	}
	if err := u.Remove(c, "Questbond"); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(addons, "QuestbondData")); err == nil {
		t.Fatal("QuestbondData left without Questbond")
	}
}

func waitFor(t *testing.T, ok func() bool) {
	t.Helper()
	for i := 0; i < 200; i++ {
		if ok() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("timeout")
}

// The releases API is asked with no-cache and If-None-Match; an unchanged release (304) gives
// the cached release back without downloading SHA256SUMS again.
func TestLatestUsesETag(t *testing.T) {
	f, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0")}, map[string]string{"Questbond": "0.7.0"})
	u := NewUpdater(ts.URL+"/latest", "", "")
	u.Cache = &ReleaseCache{}
	r1, err := u.Latest()
	if err != nil {
		t.Fatal(err)
	}
	r2, err := u.Latest()
	if err != nil || r2 != r1 || f.hits["304"] != 1 || f.hits["/dl/SHA256SUMS"] != 1 || f.hits["no-cache"] != 1 {
		t.Fatalf("%v %v %v", err, r2 == r1, f.hits)
	}
	f.tag = "v0.7.1"
	r3, err := u.Latest()
	if err != nil || r3 == r1 || r3.Tag != "v0.7.1" || f.hits["/dl/SHA256SUMS"] != 2 {
		t.Fatalf("new release not fetched: %v %v", err, f.hits)
	}
}

// A new addon in the catalog shows up as "new" after the next Refresh (every 5 minutes, or
// when the window opens), without "Check for updates", and is announced exactly once.
func TestLauncherRefreshShowsNewAddon(t *testing.T) {
	wow, _ := mkWoW(t)
	f, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0")}, map[string]string{"Questbond": "0.7.0"})
	off := false
	h := &fakeHost{cfg: Config{WoW: wow, Code: "GS-ABCD-EFGH-IJKL", AutoUpdate: &off, KnownAddons: []string{"Questbond"}}}
	l := NewLauncher(h, ts.URL+"/latest", "", func(string) {})
	l.Check()
	if len(l.State().Addons) != 1 || len(h.notes) != 0 {
		t.Fatalf("%+v %v", l.State().Addons, h.notes)
	}
	catalogHits := f.hits["/dl/addons.json"]
	l.Refresh() // unchanged release: 304, catalog not downloaded again
	if f.hits["/dl/addons.json"] != catalogHits || f.hits["304"] != 1 {
		t.Fatalf("unchanged release downloaded again: %v", f.hits)
	}

	// New release with Tavern Hold'em.
	f.tag = "v0.8.0"
	f.files["TavernHoldem.zip"] = addonZip("TavernHoldem", "0.1.0")
	withCatalog(f, map[string]string{"Questbond": "0.7.0", "TavernHoldem": "0.1.0"})
	l.Refresh()
	st := l.State()
	var th *AddonStatus
	for i := range st.Addons {
		if st.Addons[i].Name == "TavernHoldem" {
			th = &st.Addons[i]
		}
	}
	if st.Release != "v0.8.0" || th == nil || !th.New || th.State != StMissing {
		t.Fatalf("new addon not shown: %+v", st)
	}
	if len(h.notes) != 1 || !strings.Contains(h.notes[0], "TavernHoldem") {
		t.Fatalf("notification: %v", h.notes)
	}
	if _, err := os.Stat(filepath.Join(wow, "Interface", "AddOns", "TavernHoldem")); err == nil {
		t.Fatal("installed without a click")
	}
	l.Refresh()
	l.Check()
	if len(h.notes) != 1 {
		t.Fatalf("announced twice: %v", h.notes)
	}
	// Next start of the launcher: still "new" until seen, but no second notification.
	l2 := NewLauncher(h, ts.URL+"/latest", "", func(string) {})
	l2.Check()
	if len(h.notes) != 1 || !containsFold(h.cfg.AnnouncedAddons, "TavernHoldem") {
		t.Fatalf("announced again after restart: %v", h.notes)
	}
}

// Opening the window (GET /) fetches the catalog in the background.
func TestLauncherWindowOpenRefreshes(t *testing.T) {
	wow, _ := mkWoW(t)
	f, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0")}, map[string]string{"Questbond": "0.7.0"})
	h := &fakeHost{cfg: Config{WoW: wow, Code: "GS-ABCD-EFGH-IJKL", KnownAddons: []string{"Questbond"}}}
	l := NewLauncher(h, ts.URL+"/latest", "", func(string) {})
	srv := httptest.NewServer(l.Handler())
	defer srv.Close()
	resp, err := http.Get(srv.URL + "/?t=" + l.token)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	waitFor(t, func() bool { return l.State().Release == "v0.7.0" })
	resp, _ = http.Get(srv.URL + "/?t=" + l.token) // within 20 s: no second request
	resp.Body.Close()
	time.Sleep(100 * time.Millisecond)
	if f.hits["/latest"] != 1 {
		t.Fatalf("window refresh not throttled: %v", f.hits)
	}
}
