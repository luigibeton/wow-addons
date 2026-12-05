package main

// Tests for "Feedback senden". All group codes here are throwaway codes made up for the tests
// (NewGroupCode or the fixed vector code below), never a real group's code.

import (
	"bytes"
	"crypto/hmac"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// Same vector as Companion/feedback/test/feedback.test.mjs: launcher and worker derive the same
// feedback group id and key from a code.
func TestFeedbackKeyVector(t *testing.T) {
	k, err := NewFeedbackKey("GS-AAAA-BBBB-CCCC-DDDD-EEEE-FFFF-GGGG-HHHH")
	if err != nil {
		t.Fatal(err)
	}
	if k.Group != "dd3e516da0591198170ac51e8f6b48c4" {
		t.Fatalf("group %s", k.Group)
	}
	if got := hexOf(k.key); got != "4d2205c57685892e4f2f87bd820c7a71ce18077df29cf2a7bf9c9917cc9cbcaf" {
		t.Fatalf("key %s", got)
	}
	g, _ := NewGroup("GS-AAAA-BBBB-CCCC-DDDD-EEEE-FFFF-GGGG-HHHH")
	if g.ID == k.Group {
		t.Fatal("feedback id must differ from the sync group id")
	}
}

func hexOf(b []byte) string {
	const h = "0123456789abcdef"
	out := make([]byte, 0, len(b)*2)
	for _, c := range b {
		out = append(out, h[c>>4], h[c&15])
	}
	return string(out)
}

func TestSanitizeSavedVariablesRemovesSecrets(t *testing.T) {
	code := NewGroupCode()
	plain := strings.ReplaceAll(strings.TrimPrefix(code, "GS-"), "-", "")
	src := `
TavernHoldemDB = {
["chips"] = {
["Luigi Beton"] = 1200,
},
["groupCode"] = "` + code + `",
["code"] = "GS-0000-1111-2222-3333-4444-5555-6666-7777",
["token"] = "abc123",
["apiKey"] = "k-999",
["auth"] = {
["secret"] = "nested",
},
["note"] = "mein Code ist ` + strings.ToLower(plain) + ` bitte nicht weitersagen",
["sessionId"] = 42,
["seat"] = {
["host"] = "Schoten Oliver",
["tid"] = "t1",
},
}
Other = { ["token"] = "not ours" }
`
	out, n, err := SanitizeSavedVariables(src, "TavernHoldemDB", code)
	if err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{code, plain, strings.ToLower(plain), "GS-0000", "abc123", "k-999", "nested", "not ours"} {
		if strings.Contains(out, bad) {
			t.Fatalf("secret %q left in:\n%s", bad, out)
		}
	}
	for _, keep := range []string{`["Luigi Beton"] = 1200`, `host = "Schoten Oliver"`, "mein Code ist [Gruppencode entfernt] bitte"} {
		if !strings.Contains(out, keep) {
			t.Fatalf("missing %q in:\n%s", keep, out)
		}
	}
	if n != 7 { // groupCode, code, token, apiKey, auth, sessionId + the code inside note
		t.Fatalf("removed %d:\n%s", n, out)
	}
	if _, err := ParseSavedVariables(out); err != nil {
		t.Fatalf("output is not readable Lua: %v\n%s", err, out)
	}
}

func TestTankListDebugLogReadable(t *testing.T) {
	src := `TankListDB = {
["debugLog"] = {
["entries"] = {
"3.000 third",
"4.000 fourth",
"1.000 first",
"2.000 second",
},
["next"] = 3,
["size"] = 400,
},
}`
	vars, err := ParseSavedVariables(src)
	if err != nil {
		t.Fatal(err)
	}
	text, _ := TankListDebugLog(vars["TankListDB"].(*Table), newRedactor(""))
	want := "1.000 first\n2.000 second\n3.000 third\n4.000 fourth\n"
	if !strings.HasSuffix(text, want) || !strings.Contains(text, "4 Einträge") {
		t.Fatalf("got:\n%s", text)
	}
}

// fakeWoW: two accounts with our SavedVariables plus files that must never be read.
func fakeWoW(t *testing.T, code string) string {
	wow := filepath.Join(t.TempDir(), "World of Warcraft", "_forever_")
	for name, ver := range map[string]string{"Questbond": "0.9.1", "TankList": "1.5.2"} {
		d := filepath.Join(wow, "Interface", "AddOns", name)
		os.MkdirAll(d, 0o755)
		os.WriteFile(filepath.Join(d, name+".toc"), []byte("## Interface: 16001\n## Version: "+ver+"\n"), 0o644)
	}
	write := func(acc, file, text string) {
		d := filepath.Join(wow, "WTF", "Account", acc, "SavedVariables")
		os.MkdirAll(d, 0o755)
		os.WriteFile(filepath.Join(d, file), []byte(text), 0o644)
	}
	write("SECRETACCOUNT123", "TankList.lua", `TankListDB = {
["debugLog"] = { ["entries"] = { "10.5 debug on", "11.0 UNIT_SPELLCAST_START nameplate3 state=secret" }, ["next"] = 3, ["size"] = 400 },
["width"] = 320,
}`)
	write("SECRETACCOUNT123", "Questbond.lua", `QuestbondDB = { ["members"] = { ["Bert-Realm"] = true }, ["code"] = "`+code+`" }`)
	write("SECRETACCOUNT123", "WeakAuras.lua", `WeakAurasSaved = { ["foreign"] = "MUST-NOT-BE-READ" }`)
	write("SECRETACCOUNT123", "Blizzard_Console.lua", `X = { ["y"] = "MUST-NOT-BE-READ" }`)
	write("ZWEITESKONTO", "TavernHoldem.lua", `TavernHoldemDB = { ["chips"] = { ["Anna"] = 900 } }`)
	write("ZWEITESKONTO", "Questbond.lua", `QuestbondDB = { broken`)
	return wow
}

func TestCollectFeedbackOnlyOurSavedVariables(t *testing.T) {
	code := NewGroupCode()
	wow := fakeWoW(t, code)
	now := time.Date(2026, 12, 5, 21, 0, 0, 0, time.UTC)
	items := CollectFeedback(wow, code, FeedbackVersionInfo{
		Catalog: &Catalog{Release: "v1.2.3", LauncherVersion: "99.0.0", Addons: []CatalogAddon{
			{Name: "Questbond", Version: "0.9.2"}, {Name: "TankList", Version: "1.5.2"}, {Name: "TavernHoldem", Version: "0.5.0"}}},
		Checked: now.Add(-12 * time.Minute), Now: now,
		Result: "Fehler: Addons: open " + filepath.Join(wow, "Interface", "x") + ": denied, code " + code})
	ids := []string{}
	all := ""
	for _, it := range items {
		ids = append(ids, it.ID)
		all += it.Name + "\n" + it.Title + "\n" + it.Text + "\n"
	}
	want := []string{"versions", "os", "sv:1:Questbond", "debug:1", "sv:1:TankList", "sv:2:Questbond", "sv:2:TavernHoldem"}
	if strings.Join(ids, ",") != strings.Join(want, ",") {
		t.Fatalf("items %v", ids)
	}
	for _, bad := range []string{"MUST-NOT-BE-READ", "SECRETACCOUNT123", "ZWEITESKONTO", wow, code, "broken"} {
		if strings.Contains(all, bad) {
			t.Fatalf("%q must not be attached:\n%s", bad, all)
		}
	}
	for _, keep := range []string{"Questbond Launcher " + Version,
		"Launcher: installiert " + Version + ", neueste laut Katalog 99.0.0 – VERALTET\n",
		"Questbond: installiert 0.9.1, neueste laut Katalog 0.9.2 – VERALTET\n",
		"TankList: installiert 1.5.2, neueste laut Katalog 1.5.2\n",
		"TavernHoldem: nicht installiert, neueste laut Katalog 0.5.0\n",
		"QuestbondData: nicht installiert (nicht im Katalog)\n",
		"Letzte Update-Prüfung: 2026-12-05 20:48:00 +00:00 (vor 12 Min.)\n",
		"Ergebnis: Fehler: Addons: open <WoW-Ordner>",
		"10.5 debug on\n11.0 UNIT_SPELLCAST_START nameplate3 state=secret", `debugLog = "→ konto1-tanklist-debug.txt"`, "Konto 2: SavedVariables TavernHoldem"} {
		if !strings.Contains(all, keep) {
			t.Fatalf("missing %q:\n%s", keep, all)
		}
	}
}

// versions.txt follows the launcher's real update checks: a computer that lags behind shows
// "VERALTET", and the last check says "nichts zu tun", "aktualisiert: …" or "Fehler: …".
func TestFeedbackVersionsFollowUpdateCheck(t *testing.T) {
	wow, addons := mkWoW(t)
	os.MkdirAll(filepath.Join(addons, "Questbond"), 0o755)
	os.WriteFile(filepath.Join(addons, "Questbond", "Questbond.toc"), []byte("## Version: 0.6.0\n"), 0o644)
	_, ts := release(t, map[string][]byte{"Questbond.zip": addonZip("Questbond", "0.7.0"), "TankList.zip": addonZip("TankList", "1.1.0")},
		map[string]string{"Questbond": "0.7.0", "TankList": "1.1.0"})
	off := false
	h := &fakeHost{cfg: Config{WoW: wow, AutoUpdate: &off, KnownAddons: []string{"Questbond", "TankList"}}}
	l := NewLauncher(h, ts.URL+"/latest", "", func(string) {})
	versions := func() string {
		_, items := l.FeedbackPreview()
		if items[0].ID != "versions" {
			t.Fatalf("first item %q", items[0].ID)
		}
		return items[0].Text
	}
	expect := func(text string, want ...string) {
		t.Helper()
		for _, w := range want {
			if !strings.Contains(text, w) {
				t.Fatalf("missing %q in:\n%s", w, text)
			}
		}
	}
	expect(versions(), "Katalog noch nicht geladen\n", "Letzte Update-Prüfung: noch keine seit dem Start\n",
		"Questbond: installiert 0.6.0, neueste laut Katalog unbekannt\n")

	l.Check() // auto-update off: the computer stays behind
	expect(versions(), "Neuester Release (Katalog): v0.7.0\n", "Ergebnis: nichts zu tun (Addon-Auto-Update aus)\n",
		"Questbond: installiert 0.6.0, neueste laut Katalog 0.7.0 – VERALTET\n",
		"TankList: nicht installiert, neueste laut Katalog 1.1.0\n", "(vor 0 Min.)")

	on := true
	h.cfg.AutoUpdate = &on
	l.Check()
	expect(versions(), "Ergebnis: aktualisiert: Questbond 0.7.0\n", "Questbond: installiert 0.7.0, neueste laut Katalog 0.7.0\n")
	l.Check()
	expect(versions(), "Ergebnis: nichts zu tun\n")

	ts.Close() // release not reachable: the old catalog stays, the check fails
	l.Check()
	expect(versions(), "Ergebnis: Fehler: Katalog: ", "Katalog zuletzt nicht erreichbar: ",
		"Questbond: installiert 0.7.0, neueste laut Katalog 0.7.0\n")
}

// fakeFeedbackWorker verifies signatures like the worker and counts what reaches it.
type fakeFeedbackWorker struct {
	mu      sync.Mutex
	allowed *FeedbackKey
	hello   int
	reports [][]byte
	nonces  map[string]bool
	rids    map[string]bool
	// loseAnswers: the next n reports are stored, but answered with 502.
	loseAnswers int
	attempts    int
	// questions: the raw answer to /v1/rueckfragen; asked: every request body that reached it
	// and every path (to prove what goes out without a click).
	questions string
	asked     [][]byte
	paths     []string
}

func (f *fakeFeedbackWorker) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	body, _ := io.ReadAll(r.Body)
	f.mu.Lock()
	defer f.mu.Unlock()
	h := r.Header.Get
	if f.allowed == nil || h("X-QB-Group") != f.allowed.Group || f.nonces[h("X-QB-Nonce")] {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	want := f.allowed.Sign(r.URL.Path, h("X-QB-Device"), h("X-QB-Time"), h("X-QB-Nonce"), body)
	if !hmac.Equal([]byte(want), []byte(h("X-QB-Sig"))) || len(h("X-QB-Device")) != 32 {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	if f.nonces == nil {
		f.nonces = map[string]bool{}
	}
	f.nonces[h("X-QB-Nonce")] = true
	f.paths = append(f.paths, r.URL.Path)
	switch r.URL.Path {
	case "/v1/hello":
		f.hello++
		if len(body) != 0 {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	case "/v1/rueckfragen":
		f.asked = append(f.asked, body)
		w.Header().Set("Content-Type", "application/json")
		if f.questions == "" {
			io.WriteString(w, `{"items":[]}`)
			return
		}
		io.WriteString(w, f.questions)
	case "/v1/feedback":
		var p struct {
			Rid string `json:"rid"`
		}
		json.Unmarshal(body, &p)
		if f.rids == nil {
			f.rids = map[string]bool{}
		}
		if !f.rids[p.Rid] { // like the worker: one report per rid
			f.rids[p.Rid] = true
			f.reports = append(f.reports, body)
		}
		f.attempts++
		if f.loseAnswers > 0 { // stored, but the answer is lost (timeout, connection drop)
			f.loseAnswers--
			w.WriteHeader(http.StatusBadGateway)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		io.WriteString(w, `{"id":"FB-7K3Q-9XAB-CD12-EF34"}`)
	}
}

func (f *fakeFeedbackWorker) count() (int, int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.hello, len(f.reports)
}

func waitFeedbackCheck(t *testing.T, l *Launcher) {
	for i := 0; i < 200; i++ {
		l.mu.Lock()
		done := !l.fb.running && !l.fb.checked.IsZero()
		l.mu.Unlock()
		if done {
			return
		}
		<-timeAfter(10)
	}
	t.Fatal("feedback check did not finish")
}

func TestFeedbackNothingSentWithoutClick(t *testing.T) {
	code := NewGroupCode()
	key, _ := NewFeedbackKey(code)
	worker := &fakeFeedbackWorker{allowed: key}
	ws := httptest.NewServer(worker)
	defer ws.Close()
	wow := fakeWoW(t, code)
	h := &fakeHost{cfg: Config{WoW: wow, Code: code, FeedbackServer: ws.URL}}
	l := NewLauncher(h, "http://127.0.0.1:1/latest", "", func(string) {})
	srv := httptest.NewServer(l.Handler())
	defer srv.Close()
	call := func(method, path string, body any) (int, []byte) {
		var rd io.Reader
		if body != nil {
			b, _ := json.Marshal(body)
			rd = bytes.NewReader(b)
		}
		req, _ := http.NewRequest(method, srv.URL+path, rd)
		req.Header.Set("X-Token", l.token)
		req.Header.Set("Content-Type", "application/json")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		out, _ := io.ReadAll(resp.Body)
		return resp.StatusCode, out
	}

	// Opening the window: only the signed hello, then the button is there.
	l.CheckFeedbackSoon()
	waitFeedbackCheck(t, l)
	_, st := call("GET", "/api/state", nil)
	var s launcherState
	json.Unmarshal(st, &s)
	if !s.Feedback || len(h.cfg.Device) != 32 {
		t.Fatalf("feedback button not shown / no device id: %s", st)
	}
	// Open the form, fill it in, review: nothing is sent.
	code1, pv := call("POST", "/api/feedback/preview", map[string]any{})
	var preview struct {
		ID    string         `json:"id"`
		Items []FeedbackItem `json:"items"`
	}
	json.Unmarshal(pv, &preview)
	if code1 != 200 || len(preview.Items) < 4 {
		t.Fatalf("preview %d %s", code1, pv)
	}
	png := append([]byte("\x89PNG\r\n\x1a\n"), make([]byte, 64)...)
	form := FeedbackForm{Preview: preview.ID, Kind: "bug", Addon: "TankList", Fields: FeedbackFields{Passiert: "Zauberleiste fehlt, Code " + code},
		Include: []string{"versions", "debug:1"}, Shot: &fbShot{Name: "bild.png", Data: base64.StdEncoding.EncodeToString(png)}}
	code2, rdy := call("POST", "/api/feedback/prepare", form)
	var ready FeedbackReady
	json.Unmarshal(rdy, &ready)
	if code2 != 200 || ready.ID == "" || strings.Contains(string(rdy), code) || len(ready.Attachments) != 2 || ready.Shot["type"] != "image/png" {
		t.Fatalf("prepare %d %s", code2, rdy)
	}
	call("GET", "/api/state", nil)
	if hello, reports := worker.count(); hello != 1 || reports != 0 {
		t.Fatalf("sent without a click: hello %d, reports %d", hello, reports)
	}
	// The click on "Senden": exactly one report, with the reviewed content.
	code3, sent := call("POST", "/api/feedback/send", map[string]string{"ready": ready.ID})
	if code3 != 200 || !strings.Contains(string(sent), "FB-7K3Q-9XAB-CD12-EF34") {
		t.Fatalf("send %d %s", code3, sent)
	}
	_, n := worker.count()
	if n != 1 {
		t.Fatalf("reports %d", n)
	}
	var got fbPayload
	json.Unmarshal(worker.reports[0], &got)
	if got.Kind != "bug" || got.Addon != "TankList" || !strings.Contains(got.Felder.Passiert, "[Gruppencode entfernt]") && got.V == 2 || strings.Contains(string(worker.reports[0]), code) {
		t.Fatalf("payload %s", worker.reports[0])
	}
	if len(got.Attachments) != 2 || got.Attachments[0].Name != "versions.txt" || !strings.Contains(got.Attachments[1].Text, "UNIT_SPELLCAST_START") || got.Shot == nil {
		t.Fatalf("attachments %+v", got.Attachments)
	}
	// A second click on the same prepared report sends nothing (no double report).
	if c, _ := call("POST", "/api/feedback/send", map[string]string{"ready": ready.ID}); c != 400 {
		t.Fatalf("second send %d", c)
	}
	if _, n := worker.count(); n != 1 {
		t.Fatalf("reports after second click %d", n)
	}
}

func TestFeedbackHiddenForGroupsNotAllowed(t *testing.T) {
	allowed, _ := NewFeedbackKey(NewGroupCode())
	worker := &fakeFeedbackWorker{allowed: allowed}
	ws := httptest.NewServer(worker)
	defer ws.Close()
	for _, code := range []string{"", "GS-ABCD", NewGroupCode()} {
		h := &fakeHost{cfg: Config{WoW: t.TempDir(), Code: code, FeedbackServer: ws.URL}}
		l := NewLauncher(h, "http://127.0.0.1:1/latest", "", func(string) {})
		l.CheckFeedbackSoon()
		waitFeedbackCheck(t, l)
		if l.State().Feedback {
			t.Fatalf("button shown for %q", code)
		}
		srv := httptest.NewServer(l.Handler())
		req, _ := http.NewRequest("POST", srv.URL+"/api/feedback/preview", strings.NewReader("{}"))
		req.Header.Set("X-Token", l.token)
		req.Header.Set("Content-Type", "application/json")
		resp, _ := http.DefaultClient.Do(req)
		if resp.StatusCode != http.StatusForbidden {
			t.Fatalf("preview for %q: %d", code, resp.StatusCode)
		}
		resp.Body.Close()
		srv.Close()
	}
	if _, n := worker.count(); n != 0 {
		t.Fatal("report sent")
	}
}

func TestBuildFeedbackLimits(t *testing.T) {
	items := []FeedbackItem{fbItem("versions", "V", "versions.txt", "x")}
	if _, err := BuildFeedback(FeedbackForm{Kind: "bug", Fields: FeedbackFields{Erwartet: strings.Repeat("ä", fbMaxField+1)}}, items, ""); err == nil {
		t.Fatal("text too long accepted")
	}
	if _, err := BuildFeedback(FeedbackForm{Kind: "spam", Fields: FeedbackFields{Passiert: "x"}}, items, ""); err == nil {
		t.Fatal("bad kind accepted")
	}
	if _, err := BuildFeedback(FeedbackForm{Kind: "bug", Fields: FeedbackFields{Passiert: ""}}, items, ""); err == nil {
		t.Fatal("empty report accepted")
	}
	svg := base64.StdEncoding.EncodeToString([]byte("<svg xmlns='http://www.w3.org/2000/svg'></svg>"))
	if _, err := BuildFeedback(FeedbackForm{Kind: "bug", Fields: FeedbackFields{Passiert: "x"}, Shot: &fbShot{Name: "a.svg", Data: svg}}, items, ""); err == nil {
		t.Fatal("svg accepted")
	}
	big := base64.StdEncoding.EncodeToString(append([]byte("\x89PNG\r\n\x1a\n"), make([]byte, fbMaxShot)...))
	if _, err := BuildFeedback(FeedbackForm{Kind: "bug", Fields: FeedbackFields{Passiert: "x"}, Shot: &fbShot{Name: "a.png", Data: big}}, items, ""); err == nil {
		t.Fatal("too large image accepted")
	}
	r, err := BuildFeedback(FeedbackForm{Kind: "wish", Fields: FeedbackFields{Passiert: "mehr Farben"}, Include: nil}, items, "")
	if err != nil || len(r.Attachments) != 0 {
		t.Fatalf("unticked attachment sent: %v %+v", err, r)
	}
	if long := fbItem("x", "x", "x.txt", strings.Repeat("a", fbMaxAttachment+10)); long.Size > fbMaxAttachment+40 {
		t.Fatalf("attachment not cut: %d", long.Size)
	}
}

// The only place in the window that calls /api/feedback/send is the "Senden" click handler.
func TestUISendsOnlyOnClick(t *testing.T) {
	b, err := uiFiles.ReadFile("ui/index.html")
	if err != nil {
		t.Fatal(err)
	}
	page := string(b)
	if n := strings.Count(page, "/api/feedback/send"); n != 1 {
		t.Fatalf("/api/feedback/send appears %d times", n)
	}
	i := strings.Index(page, `$("fbSend").onclick`)
	j := strings.Index(page, "/api/feedback/send")
	k := strings.Index(page[i+1:], "\n$(")
	if i < 0 || j < i || (k >= 0 && j > i+1+k) {
		t.Fatal(`/api/feedback/send must only be called inside $("fbSend").onclick`)
	}
}

func timeAfter(ms int) <-chan time.Time { return time.After(time.Duration(ms) * time.Millisecond) }
