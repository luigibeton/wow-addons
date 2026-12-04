package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"
)

// --- Lua reader ------------------------------------------------------------------------

const svSample = `
QuestbondDB = {
["members"] = {
["Bert-Realm"] = true,
},
["chars"] = {
["Anna-Realm"] = {
["v"] = 3,
["h"] = "1x2y3z",
["q"] = "0:2.6",
["log"] = "",
["t"] = 1700000000,
["lvl"] = 12,
["map"] = 1429,
["race"] = 1,
["class"] = 1,
["fac"] = "Alliance",
["hist"] = {
{
["f"] = 2,
["t"] = 3,
["a"] = "9",
["r"] = "",
}, -- [1]
},
},
},
["names"] = {
["deDE"] = {
[176] = "Gesucht: \"Hogger\"\\n",
},
},
}
OtherVar = nil
Third = { 1, 2.5, -3, 'x', [[long]], key = false }
`

func TestParseSavedVariables(t *testing.T) {
	vars, err := ParseSavedVariables(svSample)
	if err != nil {
		t.Fatal(err)
	}
	db := vars["QuestbondDB"].(*Table)
	anna := db.Sub("chars").Sub("Anna-Realm")
	if anna.Num("v") != 3 || anna.Str("q") != "0:2.6" || anna.Str("fac") != "Alliance" {
		t.Fatalf("anna %+v", anna.Hash)
	}
	if got := db.Sub("names").Sub("deDE").Str("176"); got != `Gesucht: "Hogger"\n` {
		t.Fatalf("escape: %q", got)
	}
	third := vars["Third"].(*Table)
	if len(third.Array) != 5 || third.Array[2].(float64) != -3 || third.Array[4].(string) != "long" || third.Get("key") != false {
		t.Fatalf("third %+v %+v", third.Array, third.Hash)
	}
	if _, err := ParseSavedVariables("X = {"); err == nil {
		t.Fatal("expected error for truncated file")
	}
}

func TestLuaQuoteRoundtrip(t *testing.T) {
	in := "a\"b\\c\td\ne\x01f]]ü"
	vars, err := ParseSavedVariables("X = " + LuaQuote(in))
	if err != nil || vars["X"] != in {
		t.Fatalf("%q %v", vars["X"], err)
	}
}

// --- crypto -----------------------------------------------------------------------------

func TestGroupCode(t *testing.T) {
	code := NewGroupCode()
	if !regexp.MustCompile(`^GS(-[0-9A-Z]{4}){8}$`).MatchString(code) {
		t.Fatal(code)
	}
	a, _ := ParseGroupCode(code)
	b, _ := ParseGroupCode(strings.ToLower(strings.ReplaceAll(code[3:], "-", " ")))
	if len(a) != 20 || string(a) != string(b) {
		t.Fatal("parse variants differ")
	}
	if _, err := ParseGroupCode("GS-1234"); err == nil {
		t.Fatal("short code accepted")
	}
	g1, _ := NewGroup(code)
	g2, _ := NewGroup(strings.ToLower(code))
	if g1.ID != g2.ID || len(g1.ID) != 32 || g1.CharID("Anna-Realm") != g2.CharID("anna-realm") {
		t.Fatal("derivation not stable")
	}
	other, _ := NewGroup(NewGroupCode())
	if other.ID == g1.ID {
		t.Fatal("ids collide")
	}
}

func TestSealOpen(t *testing.T) {
	g, _ := NewGroup(NewGroupCode())
	cid, ct := g.Seal("Anna-Realm", "S\tAnna-Realm\t3", 3)
	name, wire, err := g.Open(cid, 3, ct)
	if err != nil || name != "Anna-Realm" || wire != "S\tAnna-Realm\t3" {
		t.Fatal(name, wire, err)
	}
	if strings.Contains(ct, "Anna") {
		t.Fatal("plaintext visible")
	}
	if _, _, err := g.Open(cid, 4, ct); err == nil {
		t.Fatal("version change not detected")
	}
	if _, _, err := g.Open(g.CharID("Bert-Realm"), 3, ct); err == nil {
		t.Fatal("char swap not detected")
	}
	other, _ := NewGroup(NewGroupCode())
	if _, _, err := other.Open(cid, 3, ct); err == nil {
		t.Fatal("other group could decrypt")
	}
}

// --- fake server with the worker's rules -----------------------------------------------

type fakeServer struct {
	mu     sync.Mutex
	groups map[string]map[string]remoteEntry
	puts   int
	writes int
}

func newFakeServer() (*fakeServer, *httptest.Server) {
	f := &fakeServer{groups: map[string]map[string]remoteEntry{}}
	return f, httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		g := f.groups[parts[1]]
		if g == nil {
			g = map[string]remoteEntry{}
			f.groups[parts[1]] = g
		}
		w.Header().Set("content-type", "application/json")
		if r.Method == "GET" {
			json.NewEncoder(w).Encode(map[string]any{"chars": g})
			return
		}
		f.puts++
		var body remoteEntry
		b, _ := io.ReadAll(r.Body)
		json.Unmarshal(b, &body)
		cur, ok := g[parts[2]]
		if ok && cur.V >= body.V {
			json.NewEncoder(w).Encode(map[string]any{"stored": false, "v": cur.V})
			return
		}
		f.writes++
		g[parts[2]] = body
		json.NewEncoder(w).Encode(map[string]any{"stored": true, "v": body.V})
	}))
}

// --- fake WoW folders ---------------------------------------------------------------------

func charSV(name string, v int, q string) string {
	return `["` + name + `"] = {
["v"] = ` + itoa(v) + `,
["h"] = "h` + itoa(v) + `",
["q"] = "` + q + `",
["log"] = "",
["t"] = 1700000000,
["lvl"] = 10,
["map"] = 1429,
["race"] = 1,
["class"] = 1,
["fac"] = "Alliance",
},
`
}

func itoa(n int) string { b, _ := json.Marshal(n); return string(b) }

func writeSV(t *testing.T, wow, account, own string, chars ...string) {
	dir := filepath.Join(wow, "WTF", "Account", account, "SavedVariables")
	os.MkdirAll(dir, 0o755)
	ownPart := ""
	if own != "" {
		ownPart = "[\"own\"] = {\n[\"" + own + "\"] = true,\n},\n"
	}
	src := "\nQuestbondDB = {\n" + ownPart + "[\"chars\"] = {\n" + strings.Join(chars, "") + "},\n}\n"
	if err := os.WriteFile(filepath.Join(dir, "Questbond.lua"), []byte(src), 0o644); err != nil {
		t.Fatal(err)
	}
}

func newWoW(t *testing.T) string {
	wow := filepath.Join(t.TempDir(), "World of Warcraft", "_forever_")
	os.MkdirAll(filepath.Join(wow, "Interface", "AddOns", "Questbond"), 0o755)
	os.WriteFile(filepath.Join(wow, "Interface", "AddOns", "Questbond", "Questbond.toc"), []byte("## Interface: 16001\n## Title: Questbond\n"), 0o644)
	return wow
}

func readData(t *testing.T, wow string) map[string]string {
	b, err := os.ReadFile(filepath.Join(wow, "Interface", "AddOns", "QuestbondData", "Data.lua"))
	if err != nil {
		t.Fatal(err)
	}
	vars, err := ParseSavedVariables(string(b))
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]string{}
	for k, v := range vars["QuestbondData"].(*Table).Sub("chars").Hash {
		out[k] = v.(string)
	}
	return out
}

func TestTwoAccountsAndAFriend(t *testing.T) {
	srv, ts := newFakeServer()
	defer ts.Close()
	code := NewGroupCode()
	g, _ := NewGroup(code)

	// My PC: account ACC1 plays Anna (db.own) and also knows Bert via gossip (must not be
	// uploaded); account ACC2 plays Zed, an older SavedVariables without "own": found via
	// the per-character folder WTF/Account/ACC2/Die Aldor/Zed.
	mine := newWoW(t)
	writeSV(t, mine, "ACC1", "Anna-Realm", charSV("Anna-Realm", 3, "0:2.6"), charSV("Bert-Realm", 1, "0"))
	writeSV(t, mine, "ACC2", "", charSV("Zed-DieAldor", 5, "a"))
	os.MkdirAll(filepath.Join(mine, "WTF", "Account", "ACC2", "Die Aldor", "Zed"), 0o755)

	// Friend's PC: Bert, never online at the same time.
	friend := newWoW(t)
	writeSV(t, friend, "BERTACC", "Bert-Realm", charSV("Bert-Realm", 4, "0:9"))

	a := NewEngine(ts.URL, mine, g)
	if err := a.Cycle(); err != nil {
		t.Fatal(err)
	}
	if strings.Join(a.Own, ",") != "Anna-Realm,Zed-DieAldor" || len(a.Friends) != 0 {
		t.Fatalf("own %v friends %v", a.Own, a.Friends)
	}

	b := NewEngine(ts.URL, friend, g)
	if err := b.Cycle(); err != nil {
		t.Fatal(err)
	}
	data := readData(t, friend)
	if !strings.HasPrefix(data["Anna-Realm"], "S\tAnna-Realm\t3\th3\t") || !strings.HasSuffix(data["Anna-Realm"], "\t0:2.6") {
		t.Fatalf("friend did not get Anna: %q", data["Anna-Realm"])
	}
	if data["Zed-DieAldor"] == "" {
		t.Fatal("friend did not get Zed")
	}
	// Bert's own state from his PC is version 4; my gossip copy (v1) was never uploaded.
	if !strings.HasPrefix(data["Bert-Realm"], "S\tBert-Realm\t4\t") {
		t.Fatalf("Bert %q", data["Bert-Realm"])
	}
	toc, _ := os.ReadFile(filepath.Join(friend, "Interface", "AddOns", "QuestbondData", "QuestbondData.toc"))
	if !strings.Contains(string(toc), "## Interface: 16001") {
		t.Fatal(string(toc))
	}

	// Back on my PC: I get Bert.
	if err := a.Cycle(); err != nil {
		t.Fatal(err)
	}
	if got := readData(t, mine)["Bert-Realm"]; !strings.HasPrefix(got, "S\tBert-Realm\t4\t") {
		t.Fatalf("mine Bert %q", got)
	}
	if !strings.Contains(strings.Join(a.Friends, ","), "Bert-Realm") {
		t.Fatal(a.Friends)
	}

	// Nothing changed: no new writes, Data.lua stays byte-identical.
	writes := srv.writes
	before, _ := os.ReadFile(filepath.Join(mine, "Interface", "AddOns", "QuestbondData", "Data.lua"))
	a.Now = func() time.Time { return time.Now().Add(time.Hour) }
	if err := a.Cycle(); err != nil {
		t.Fatal(err)
	}
	after, _ := os.ReadFile(filepath.Join(mine, "Interface", "AddOns", "QuestbondData", "Data.lua"))
	if srv.writes != writes || string(before) != string(after) {
		t.Fatal("idle cycle wrote something")
	}

	// Anna logs out with a new version: the file change is noticed and uploaded.
	a.SavedVariablesChanged(0)
	writeSV(t, mine, "ACC1", "Anna-Realm", charSV("Anna-Realm", 4, "0:3.6"))
	future := time.Now().Add(time.Minute)
	os.Chtimes(filepath.Join(mine, "WTF", "Account", "ACC1", "SavedVariables", "Questbond.lua"), future, future)
	a.Now = func() time.Time { return future.Add(5 * time.Second) }
	if !a.SavedVariablesChanged(2 * time.Second) {
		t.Fatal("change not seen")
	}
	if err := a.Cycle(); err != nil {
		t.Fatal(err)
	}
	if err := b.Cycle(); err != nil {
		t.Fatal(err)
	}
	if got := readData(t, friend)["Anna-Realm"]; !strings.HasPrefix(got, "S\tAnna-Realm\t4\t") {
		t.Fatalf("friend has old Anna %q", got)
	}

	// Lost SavedVariables: Anna is back at version 1 locally; the server keeps 4 and the
	// app puts v4 into Data.lua, so the addon can jump past it.
	writeSV(t, mine, "ACC1", "Anna-Realm", charSV("Anna-Realm", 1, "0"))
	if err := a.Cycle(); err != nil {
		t.Fatal(err)
	}
	if got := readData(t, mine)["Anna-Realm"]; !strings.HasPrefix(got, "S\tAnna-Realm\t4\t") {
		t.Fatalf("server did not keep the higher version: %q", got)
	}

	// The server only ever saw ids and ciphertext.
	for gid, chars := range srv.groups {
		if gid != g.ID {
			continue
		}
		for cid, e := range chars {
			if strings.Contains(cid+e.CT, "Anna") || strings.Contains(cid+e.CT, "Bert") {
				t.Fatal("name leaked to server")
			}
		}
	}

	// Self-healing: the server loses Bert's entry (e.g. two writes raced in KV); Bert's app
	// notices on the next fetch and uploads again.
	delete(srv.groups[g.ID], g.CharID("Bert-Realm"))
	if err := b.Cycle(); err != nil {
		t.Fatal(err)
	}
	if _, ok := srv.groups[g.ID][g.CharID("Bert-Realm")]; !ok {
		t.Fatal("lost entry not re-uploaded")
	}
}

func TestFindWoWHelpers(t *testing.T) {
	wow := newWoW(t)
	root := filepath.Dir(wow)
	if NormalizeWoWDir(`"`+root+`"`) != wow || !IsWoWDir(wow) || IsWoWDir(root) {
		t.Fatal("normalize")
	}
	if _, err := WriteData(filepath.Join(t.TempDir(), "nowow"), nil, time.Now()); err == nil {
		t.Fatal("wrote into a non-WoW folder")
	}
}

// WoW Forever: realm folder "93", character folders "First-Surname", addon keys
// "First Surname" (no realm).
func TestForeverNames(t *testing.T) {
	_, ts := newFakeServer()
	defer ts.Close()
	g, _ := NewGroup(NewGroupCode())

	mine := newWoW(t)
	for _, c := range []string{"Luigi-Beton", "Schoten-Oliver"} {
		os.MkdirAll(filepath.Join(mine, "WTF", "Account", "KONTO1", "93", c), 0o755)
	}
	// Old SavedVariables without "own": only the folders say which characters are mine.
	// "Pia Pfeffer" is a friend known by gossip and must not be uploaded.
	writeSV(t, mine, "KONTO1", "", charSV("Luigi Beton", 2, "0:4"), charSV("Schoten Oliver", 7, "9"), charSV("Pia Pfeffer", 3, "1"))

	friend := newWoW(t)
	os.MkdirAll(filepath.Join(friend, "WTF", "Account", "KONTO2", "93", "Martini-Bierpong"), 0o755)
	writeSV(t, friend, "KONTO2", "Martini Bierpong", charSV("Martini Bierpong", 1, "0"))

	a := NewEngine(ts.URL, mine, g)
	if err := a.Cycle(); err != nil {
		t.Fatal(err)
	}
	if strings.Join(a.Own, ",") != "Luigi Beton,Schoten Oliver" {
		t.Fatalf("own %v", a.Own)
	}
	b := NewEngine(ts.URL, friend, g)
	if err := b.Cycle(); err != nil {
		t.Fatal(err)
	}
	data := readData(t, friend)
	if !strings.HasPrefix(data["Luigi Beton"], "S\tLuigi Beton\t2\t") || !strings.HasPrefix(data["Schoten Oliver"], "S\tSchoten Oliver\t7\t") {
		t.Fatalf("friend data %q", data)
	}
	if _, ok := data["Pia Pfeffer"]; ok {
		t.Fatal("gossip copy uploaded")
	}
	if strings.Join(b.Friends, ",") != "Luigi Beton,Schoten Oliver" || strings.Join(b.Own, ",") != "Martini Bierpong" {
		t.Fatalf("friend view own=%v friends=%v", b.Own, b.Friends)
	}
}

func TestFoldName(t *testing.T) {
	for _, s := range []string{"Luigi Beton", "Luigi-Beton", "luigi-beton", "LUIGI BETON"} {
		if foldName(s) != "luigibeton" {
			t.Fatal(s)
		}
	}
	if foldName("Zed-Die Aldor") != foldName("Zed-DieAldor") {
		t.Fatal("realm spaces")
	}
}

func TestMigrateOldConfig(t *testing.T) {
	dir := t.TempDir()
	oldPath := filepath.Join(dir, "GruppenStand", "config.json")
	newPath := filepath.Join(dir, "Questbond", "config.json")
	on := false
	saveConfig(oldPath, Config{Server: "https://x", Code: "GS-ABCD", WoW: `D:\Gaming\World of Warcraft\_forever_`, Autostart: &on})
	if !migrateConfig(oldPath, newPath) {
		t.Fatal("not migrated")
	}
	c := loadConfig(newPath)
	if c.Code != "GS-ABCD" || c.WoW != `D:\Gaming\World of Warcraft\_forever_` || c.Server != "https://x" || c.Autostart == nil || *c.Autostart {
		t.Fatalf("%+v", c)
	}
	// existing new config is never overwritten
	saveConfig(oldPath, Config{Code: "GS-OTHER"})
	if migrateConfig(oldPath, newPath) || loadConfig(newPath).Code != "GS-ABCD" {
		t.Fatal("overwrote new config")
	}
	if migrateConfig(filepath.Join(dir, "missing.json"), filepath.Join(dir, "n2.json")) {
		t.Fatal("migrated from nothing")
	}
}

func TestMigrateFromHearthbound(t *testing.T) {
	dir := t.TempDir()
	oldPath := filepath.Join(dir, "Hearthbound", "config.json")
	newPath := filepath.Join(dir, "Questbond", "config.json")
	saveConfig(oldPath, Config{Server: "https://x", Code: "GS-HB12"})
	if !migrateConfig(oldPath, newPath) || loadConfig(newPath).Code != "GS-HB12" {
		t.Fatal("config not taken over from Hearthbound")
	}

	sv := filepath.Join(dir, "WTF", "Account", "ACC1", "SavedVariables")
	os.MkdirAll(sv, 0o755)
	old := "\nHearthboundDB = {\n[\"members\"] = {\n[\"Luigi Beton\"] = true,\n},\n}\n"
	os.WriteFile(filepath.Join(sv, "Hearthbound.lua"), []byte(old), 0o644)
	acc := Accounts(dir)[0]
	if !MigrateSavedVariables(acc) {
		t.Fatal("SavedVariables not migrated")
	}
	b, _ := os.ReadFile(acc.SVPath)
	vars, err := ParseSavedVariables(string(b))
	if err != nil {
		t.Fatal(err)
	}
	if db, _ := vars["QuestbondDB"].(*Table); db == nil || db.Sub("members").Hash["Luigi Beton"] != true {
		t.Fatalf("%v", vars)
	}
	if MigrateSavedVariables(acc) {
		t.Fatal("migrated twice")
	}
	if _, err := os.Stat(filepath.Join(sv, "Hearthbound.lua")); err != nil {
		t.Fatal("old file removed")
	}
}
