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
	"strings"
	"testing"
)

// fakeRelease serves a GitHub "latest release" with the given files plus SHA256SUMS.
type fakeRelease struct {
	tag             string
	launcherVersion string
	files           map[string][]byte
	sums            map[string]string // overrides
	hits            map[string]int
}

func (f *fakeRelease) server(t *testing.T) *httptest.Server {
	var ts *httptest.Server
	ts = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.hits[r.URL.Path]++
		if r.URL.Path == "/latest" {
			// ETag like GitHub: changes with the release; a matching If-None-Match gets 304.
			etag := fmt.Sprintf(`"%s-%d"`, f.tag, len(f.files))
			if r.Header.Get("If-None-Match") == etag {
				f.hits["304"]++
				w.WriteHeader(http.StatusNotModified)
				return
			}
			if r.Header.Get("Cache-Control") == "no-cache" {
				f.hits["no-cache"]++
			}
			w.Header().Set("ETag", etag)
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
	asset, inner := appAsset("darwin")
	newBin := []byte("NEW BINARY")
	file := mkzip(map[string]string{inner: string(newBin)})
	f := &fakeRelease{tag: "v100.0.0", launcherVersion: "99.0.0", hits: map[string]int{}, files: map[string][]byte{asset: file}}
	withCatalog(f, nil)
	ts := f.server(t)
	exe := filepath.Join(t.TempDir(), "Questbond.exe")
	os.WriteFile(exe, []byte("OLD"), 0o755)
	u := NewUpdater(ts.URL+"/latest", "", exe)
	c := load(t, u)
	if v, err := u.DownloadApp(c, "darwin"); err != nil || v != "99.0.0" {
		t.Fatalf("%q %v", v, err)
	}
	if v, _ := u.DownloadApp(c, "darwin"); v != "99.0.0" || f.hits["/dl/"+asset] != 1 {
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
	// A legacy catalog has no launcher version. Its tag cannot trigger a download.
	f.launcherVersion = ""
	withCatalog(f, nil)
	if v, err := u.DownloadApp(load(t, u), "darwin"); err != nil || v != "" || f.hits["/dl/"+asset] != 1 {
		t.Fatalf("legacy catalog triggered a launcher update: %q, %v", v, err)
	}
}
