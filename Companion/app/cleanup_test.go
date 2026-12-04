package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func mkAddon(t *testing.T, addons, name, toc string) {
	t.Helper()
	os.MkdirAll(filepath.Join(addons, name), 0o755)
	os.WriteFile(filepath.Join(addons, name, name+".toc"), []byte(toc), 0o644)
	os.WriteFile(filepath.Join(addons, name, "x.lua"), []byte("-- x"), 0o644)
}

func exists(p string) bool { _, err := os.Lstat(p); return err == nil }

func TestCleanupOld(t *testing.T) {
	wow, addons := mkWoW(t)
	mkAddon(t, addons, "Hearthbound", "## Interface: 16001\n## Title: Hearthbound\n## Author: Bibi\n")
	mkAddon(t, addons, "HearthboundData", "## Title: Hearthbound Data\n")
	mkAddon(t, addons, "GruppenStand", "## Title: |cff7fb8d8GruppenStand|r\n")
	mkAddon(t, addons, "GruppenStandData", "## Title: Somebody else's addon\n## Author: Someone\n") // not ours
	mkAddon(t, addons, "Questie", "## Title: Questie\n")

	sv1 := filepath.Join(wow, "WTF", "Account", "ACC1", "SavedVariables")
	sv2 := filepath.Join(wow, "WTF", "Account", "ACC2", "SavedVariables")
	os.MkdirAll(sv1, 0o755)
	os.MkdirAll(sv2, 0o755)
	for _, f := range []string{"Questbond.lua", "Hearthbound.lua", "Hearthbound.lua.bak", "GruppenStand.lua", "Questie.lua"} {
		os.WriteFile(filepath.Join(sv1, f), []byte("x"), 0o644)
	}
	os.WriteFile(filepath.Join(sv2, "Hearthbound.lua"), []byte("x"), 0o644) // not taken over yet

	appdata := t.TempDir()
	cfg := filepath.Join(appdata, "Questbond", "config.json")
	saveConfig(cfg, Config{Code: NewGroupCode()})
	for _, d := range []string{"Hearthbound", "GruppenStand", "Other"} {
		os.MkdirAll(filepath.Join(appdata, d), 0o700)
		os.WriteFile(filepath.Join(appdata, d, "config.json"), []byte("{}"), 0o600)
	}

	// Questbond not installed yet: only the data addon goes, the old addon stays.
	done := CleanupOldFiles(wow, cfg)
	if exists(filepath.Join(addons, "HearthboundData")) || !exists(filepath.Join(addons, "Hearthbound")) || !exists(filepath.Join(addons, "GruppenStand")) {
		t.Fatalf("before Questbond: %v", done)
	}
	if !exists(filepath.Join(sv1, "Hearthbound.lua")) {
		t.Fatal("SavedVariables of an installed old addon removed")
	}

	// With Questbond: the rest goes.
	mkAddon(t, addons, "Questbond", "## Title: Questbond\n## Version: 0.6.0\n")
	done = append(done, CleanupOldFiles(wow, cfg)...)
	t.Logf("%s", strings.Join(done, "\n"))
	for _, d := range []string{"Hearthbound", "HearthboundData", "GruppenStand"} {
		if exists(filepath.Join(addons, d)) {
			t.Fatal(d + " not removed")
		}
	}
	for _, d := range []string{"GruppenStandData", "Questie", "Questbond"} {
		if !exists(filepath.Join(addons, d)) {
			t.Fatal(d + " removed")
		}
	}
	for _, f := range []string{"Hearthbound.lua", "Hearthbound.lua.bak", "GruppenStand.lua"} {
		if exists(filepath.Join(sv1, f)) {
			t.Fatal(f + " not removed")
		}
	}
	if !exists(filepath.Join(sv1, "Questbond.lua")) || !exists(filepath.Join(sv1, "Questie.lua")) || !exists(filepath.Join(sv2, "Hearthbound.lua")) {
		t.Fatal("removed SavedVariables it must keep")
	}
	if exists(filepath.Join(appdata, "Hearthbound")) || exists(filepath.Join(appdata, "GruppenStand")) || !exists(filepath.Join(appdata, "Other")) {
		t.Fatal("old config folders")
	}
	if e, _ := os.ReadDir(filepath.Join(wow, "Interface", ".questbond-update")); len(e) != 0 {
		t.Fatalf("trash left over: %v", e)
	}
	if again := CleanupOldFiles(wow, cfg); len(again) != 0 {
		t.Fatalf("second run: %v", again)
	}
}

func TestCleanupKeepsDevAndForeign(t *testing.T) {
	wow, addons := mkWoW(t)
	mkAddon(t, addons, "Questbond", "## Title: Questbond\n")
	mkAddon(t, addons, "Hearthbound", "## Title: Hearthbound\n")
	os.MkdirAll(filepath.Join(addons, "Hearthbound", ".git"), 0o755) // developer checkout
	os.MkdirAll(filepath.Join(addons, "GruppenStand"), 0o755)        // no .toc
	appdata := t.TempDir()
	// Portable config (not in a "Questbond" folder) and a config without code: never touched.
	os.MkdirAll(filepath.Join(appdata, "Hearthbound"), 0o700)
	if done := CleanupOldFiles(wow, filepath.Join(appdata, "questbond-config.json")); len(done) != 0 {
		t.Fatalf("%v", done)
	}
	cfg := filepath.Join(appdata, "Questbond", "config.json")
	saveConfig(cfg, Config{})
	if done := CleanupOldFiles(wow, cfg); len(done) != 0 || !exists(filepath.Join(appdata, "Hearthbound")) {
		t.Fatalf("%v", done)
	}
	if !exists(filepath.Join(addons, "Hearthbound")) || !exists(filepath.Join(addons, "GruppenStand")) {
		t.Fatal("removed a folder that is not ours")
	}
}

func TestCleanupShownInWindow(t *testing.T) {
	h := &fakeHost{}
	l := NewLauncher(h, "http://127.0.0.1:1/latest", "", func(string) {})
	l.SetCleaned([]string{`Interface\AddOns\Hearthbound`})
	if s := l.State(); len(s.Cleaned) != 1 {
		t.Fatal(s.Cleaned)
	}
	if err := l.action("dismiss-cleaned", "", false); err != nil || len(l.State().Cleaned) != 0 {
		t.Fatal("dismiss")
	}
}
