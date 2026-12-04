package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// fakeRelease serves a GitHub "latest release" with the given files plus SHA256SUMS.
type fakeRelease struct {
	tag   string
	files map[string][]byte
	sums  map[string]string // overrides
	hits  map[string]int
}

func (f *fakeRelease) server(t *testing.T) *httptest.Server {
	var ts *httptest.Server
	ts = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.hits[r.URL.Path]++
		if r.URL.Path == "/latest" {
			rel := Release{Tag: f.tag}
			for n := range f.files {
				rel.Assets = append(rel.Assets, Asset{Name: n, URL: ts.URL + "/dl/" + n})
			}
			rel.Assets = append(rel.Assets, Asset{Name: "SHA256SUMS", URL: ts.URL + "/dl/SHA256SUMS"})
			json.NewEncoder(w).Encode(rel)
			return
		}
		name := strings.TrimPrefix(r.URL.Path, "/dl/")
		if name == "SHA256SUMS" {
			for n, b := range f.files {
				s := sha256.Sum256(b)
				h := hex.EncodeToString(s[:])
				if o, ok := f.sums[n]; ok {
					h = o
				}
				fmt.Fprintf(w, "%s  %s\n", h, n)
			}
			return
		}
		b, ok := f.files[name]
		if !ok {
			http.NotFound(w, r)
			return
		}
		w.Write(b)
	}))
	t.Cleanup(ts.Close)
	return ts
}

func mkzip(files map[string]string) []byte {
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for n, c := range files {
		w, _ := zw.Create(n)
		w.Write([]byte(c))
	}
	zw.Close()
	return buf.Bytes()
}

func addonZip(name, ver string) []byte {
	return mkzip(map[string]string{
		name + "/" + name + ".toc": "## Interface: 16001\n## Title: " + name + "\n## Version: " + ver + "\n",
		name + "/Main.lua":         "-- " + name + " " + ver + "\n",
	})
}

func mkWoW(t *testing.T) (wow, addons string) {
	wow = filepath.Join(t.TempDir(), "_forever_")
	addons = filepath.Join(wow, "Interface", "AddOns")
	os.MkdirAll(addons, 0o755)
	os.MkdirAll(filepath.Join(wow, "WTF"), 0o755)
	return
}

func read(p string) string { b, _ := os.ReadFile(p); return string(b) }

func TestUpdateAddons(t *testing.T) {
	wow, addons := mkWoW(t)
	// Foreign addon and our data folder are never touched.
	os.MkdirAll(filepath.Join(addons, "Questie"), 0o755)
	os.WriteFile(filepath.Join(addons, "Questie", "x.lua"), []byte("keep"), 0o644)
	os.MkdirAll(filepath.Join(addons, "QuestbondData"), 0o755)
	os.WriteFile(filepath.Join(addons, "QuestbondData", "Data.lua"), []byte("data"), 0o644)

	f := &fakeRelease{tag: "v0.6.0", hits: map[string]int{}, files: map[string][]byte{
		"Questbond.zip": addonZip("Questbond", "0.6.0"),
		"TankList.zip":  addonZip("TankList", "1.1.0"),
	}}
	ts := f.server(t)
	state := filepath.Join(t.TempDir(), "installed.json")
	u := NewUpdater(ts.URL+"/latest", wow, state, "")
	r, err := u.Latest()
	if err != nil {
		t.Fatal(err)
	}
	done, err := u.UpdateAddons(r)
	if err != nil || len(done) != 2 {
		t.Fatalf("first install: %v %v", done, err)
	}
	if !strings.Contains(read(filepath.Join(addons, "Questbond", "Questbond.toc")), "0.6.0") ||
		!strings.Contains(read(filepath.Join(addons, "TankList", "Main.lua")), "1.1.0") {
		t.Fatal("not installed")
	}
	if read(filepath.Join(addons, "Questie", "x.lua")) != "keep" || read(filepath.Join(addons, "QuestbondData", "Data.lua")) != "data" {
		t.Fatal("touched a foreign folder")
	}
	if e, _ := os.ReadDir(filepath.Join(wow, "Interface", ".questbond-update")); len(e) != 0 {
		t.Fatalf("temp left over: %v", e)
	}

	// Same release again: nothing downloaded.
	before := f.hits["/dl/Questbond.zip"]
	r, _ = u.Latest()
	if done, err := u.UpdateAddons(r); err != nil || len(done) != 0 || f.hits["/dl/Questbond.zip"] != before {
		t.Fatalf("reinstalled: %v %v", done, err)
	}

	// New Questbond: replaced, a stale file of the old version disappears.
	os.WriteFile(filepath.Join(addons, "Questbond", "Old.lua"), []byte("old"), 0o644)
	f.files["Questbond.zip"] = addonZip("Questbond", "0.6.1")
	r, _ = u.Latest()
	done, err = u.UpdateAddons(r)
	if err != nil || len(done) != 1 || done[0] != "Questbond 0.6.1" {
		t.Fatalf("update: %v %v", done, err)
	}
	if _, err := os.Stat(filepath.Join(addons, "Questbond", "Old.lua")); err == nil {
		t.Fatal("old file kept")
	}

	// Deleted by the user: installed again.
	os.RemoveAll(filepath.Join(addons, "TankList"))
	r, _ = u.Latest()
	if done, _ := u.UpdateAddons(r); len(done) != 1 || done[0] != "TankList 1.1.0" {
		t.Fatalf("reinstall: %v", done)
	}
}

func TestUpdateAddonsRefuses(t *testing.T) {
	wow, addons := mkWoW(t)
	f := &fakeRelease{tag: "v0.6.0", hits: map[string]int{}, files: map[string][]byte{
		"Questbond.zip": addonZip("Questbond", "0.6.0"),
		"TankList.zip":  mkzip(map[string]string{"TankList/TankList.toc": "## Version: 1.1.0\n", "Questie/evil.lua": "x"}),
	}, sums: map[string]string{}}
	ts := f.server(t)
	u := NewUpdater(ts.URL+"/latest", wow, filepath.Join(t.TempDir(), "s.json"), "")

	// Wrong checksum: nothing written.
	f.sums["Questbond.zip"] = strings.Repeat("0", 64)
	r, _ := u.Latest()
	if done, err := u.UpdateAddons(r); err == nil || len(done) != 0 {
		t.Fatalf("accepted: %v %v", done, err)
	}
	if _, err := os.Stat(filepath.Join(addons, "Questbond")); err == nil {
		t.Fatal("installed despite bad checksum")
	}
	// Zip reaching into another folder: refused.
	if _, err := os.Stat(filepath.Join(addons, "Questie")); err == nil {
		t.Fatal("wrote into a foreign folder")
	}
	// Developer checkout (.git) and a newer installed version are left alone.
	delete(f.sums, "Questbond.zip")
	os.MkdirAll(filepath.Join(addons, "Questbond", ".git"), 0o755)
	os.WriteFile(filepath.Join(addons, "Questbond", "Questbond.toc"), []byte("## Version: 9.9.9\n"), 0o644)
	f.files["TankList.zip"] = addonZip("TankList", "1.1.0")
	os.MkdirAll(filepath.Join(addons, "TankList"), 0o755)
	os.WriteFile(filepath.Join(addons, "TankList", "TankList.toc"), []byte("## Version: 1.2.0\n"), 0o644)
	r, _ = u.Latest()
	if done, err := u.UpdateAddons(r); err != nil || len(done) != 0 {
		t.Fatalf("touched dev/newer: %v %v", done, err)
	}
	if !strings.Contains(read(filepath.Join(addons, "Questbond", "Questbond.toc")), "9.9.9") ||
		!strings.Contains(read(filepath.Join(addons, "TankList", "TankList.toc")), "1.2.0") {
		t.Fatal("overwritten")
	}
}

func TestNewerVersion(t *testing.T) {
	for _, c := range []struct {
		a, b string
		want bool
	}{{"0.6.0", "0.5.9", true}, {"1.10.0", "1.9.2", true}, {"0.6.0", "0.6.0", false}, {"0.6", "0.6.1", false}, {"v1.0.0", "0.9", true}} {
		if NewerVersion(c.a, c.b) != c.want {
			t.Errorf("%s > %s", c.a, c.b)
		}
	}
}

func TestSelfUpdate(t *testing.T) {
	asset, inner := appAsset()
	if asset == "" {
		t.Skip("no app asset on " + runtime.GOOS)
	}
	newBin := []byte("NEW BINARY")
	file := newBin
	if inner != "" {
		file = mkzip(map[string]string{inner: string(newBin)})
	}
	f := &fakeRelease{tag: "v99.0.0", hits: map[string]int{}, files: map[string][]byte{asset: file}}
	ts := f.server(t)
	exe := filepath.Join(t.TempDir(), "Questbond.exe")
	os.WriteFile(exe, []byte("OLD"), 0o755)
	u := NewUpdater(ts.URL+"/latest", "", "", exe)
	r, err := u.Latest()
	if err != nil {
		t.Fatal(err)
	}
	if v, err := u.DownloadApp(r); err != nil || v != "99.0.0" {
		t.Fatalf("%q %v", v, err)
	}
	if v, _ := u.DownloadApp(r); v != "" || f.hits["/dl/"+asset] != 1 {
		t.Fatal("downloaded twice")
	}
	if read(exe) != "OLD" {
		t.Fatal("running exe replaced right away")
	}
	swapped, err := ApplyPendingApp(exe)
	if err != nil || !swapped || read(exe) != string(newBin) {
		t.Fatalf("swap: %v %v %q", swapped, err, read(exe))
	}
	if swapped, _ := ApplyPendingApp(exe); swapped {
		t.Fatal("swapped twice")
	}
	if _, err := os.Stat(exe + ".old"); err == nil {
		t.Fatal(".old not cleaned up")
	}
	// Tampered .new: discarded.
	os.WriteFile(exe+".new", []byte("EVIL"), 0o755)
	os.WriteFile(exe+".new.sha256", []byte(strings.Repeat("0", 64)), 0o644)
	if swapped, err := ApplyPendingApp(exe); swapped || err == nil || read(exe) != string(newBin) {
		t.Fatal("tampered update applied")
	}
	// Same or older release: nothing to do.
	f.tag = "v" + Version
	r, _ = u.Latest()
	if v, _ := u.DownloadApp(r); v != "" {
		t.Fatal("downloaded same version")
	}
}
