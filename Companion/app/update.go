package main

// Release access for the launcher: reads the newest GitHub release of luigibeton/wow-addons
// (public, no token), downloads assets checked against SHA256SUMS of the same release, and
// handles the app's self-update (<exe>.new, swapped in at the next start). The addon catalog
// and installing/removing addons are in catalog.go.

import (
	"archive/zip"
	"bufio"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

const DefaultReleaseAPI = "https://api.github.com/repos/luigibeton/wow-addons/releases/latest"

// ManagedAddons: the addons of a release without addons.json (v0.6.0).
var ManagedAddons = []string{"Questbond", "TankList"}

const maxDownload = 64 << 20

type Asset struct {
	Name string `json:"name"`
	URL  string `json:"browser_download_url"`
}

type Release struct {
	Tag    string  `json:"tag_name"`
	Assets []Asset `json:"assets"`
	sums   map[string]string
}

func (r *Release) asset(name string) *Asset {
	for i := range r.Assets {
		if r.Assets[i].Name == name {
			return &r.Assets[i]
		}
	}
	return nil
}

type Updater struct {
	API   string
	HTTP  *http.Client
	WoW   string
	Exe   string // path of the running app (self-update); "" = no self-update
	Log   func(string)
	Cache *ReleaseCache // optional: conditional requests for Latest
}

// ReleaseCache remembers the last answer of the releases API with its ETag. The launcher asks
// every 5 minutes; GitHub answers an unchanged release with 304, which does not count against
// the API limit (60 requests per hour without login) and needs no new SHA256SUMS download.
// Every request also carries "Cache-Control: no-cache", so a new release shows up at once.
type ReleaseCache struct {
	mu   sync.Mutex
	etag string
	rel  *Release
}

func NewUpdater(api, wow, exe string) *Updater {
	if api == "" {
		api = DefaultReleaseAPI
	}
	return &Updater{API: api, HTTP: &http.Client{Timeout: 60 * time.Second}, WoW: wow,
		Exe: exe, Log: func(string) {}}
}

func (u *Updater) get(url string, limit int64) ([]byte, error) {
	req, err := http.NewRequest("GET", url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "Questbond-Launcher/"+Version)
	req.Header.Set("Accept", "application/vnd.github+json")
	resp, err := u.HTTP.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return nil, fmt.Errorf("%s: HTTP %d", path.Base(url), resp.StatusCode)
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if err != nil {
		return nil, err
	}
	if int64(len(b)) > limit {
		return nil, fmt.Errorf("%s: zu groß (too large)", path.Base(url))
	}
	return b, nil
}

// Latest fetches the newest release and its SHA256SUMS. With a Cache an unchanged release
// (HTTP 304) returns the cached *Release itself, so callers can compare pointers.
func (u *Updater) Latest() (*Release, error) {
	req, err := http.NewRequest("GET", u.API, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "Questbond-Launcher/"+Version)
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("Cache-Control", "no-cache")
	var cached *Release
	if u.Cache != nil {
		u.Cache.mu.Lock()
		if u.Cache.rel != nil && u.Cache.etag != "" {
			cached = u.Cache.rel
			req.Header.Set("If-None-Match", u.Cache.etag)
		}
		u.Cache.mu.Unlock()
	}
	resp, err := u.HTTP.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotModified && cached != nil {
		return cached, nil
	}
	if resp.StatusCode != 200 {
		return nil, fmt.Errorf("%s: HTTP %d", path.Base(u.API), resp.StatusCode)
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20+1))
	if err != nil {
		return nil, err
	}
	if len(b) > 4<<20 {
		return nil, fmt.Errorf("%s: zu groß (too large)", path.Base(u.API))
	}
	var r Release
	if err := json.Unmarshal(b, &r); err != nil {
		return nil, err
	}
	a := r.asset("SHA256SUMS")
	if a == nil {
		return nil, fmt.Errorf("Release %s hat keine SHA256SUMS", r.Tag)
	}
	sb, err := u.get(a.URL, 1<<20)
	if err != nil {
		return nil, err
	}
	r.sums = ParseSums(sb)
	if u.Cache != nil {
		u.Cache.mu.Lock()
		u.Cache.etag, u.Cache.rel = resp.Header.Get("ETag"), &r
		u.Cache.mu.Unlock()
	}
	return &r, nil
}

// ParseSums reads sha256sum output ("<hex>  <name>" or "<hex> *<name>").
func ParseSums(b []byte) map[string]string {
	out := map[string]string{}
	sc := bufio.NewScanner(bytes.NewReader(b))
	for sc.Scan() {
		f := strings.Fields(sc.Text())
		if len(f) == 2 && len(f[0]) == 64 {
			out[strings.TrimPrefix(f[1], "*")] = strings.ToLower(f[0])
		}
	}
	return out
}

// download fetches a release asset and checks it against SHA256SUMS.
func (u *Updater) download(r *Release, name string) ([]byte, string, error) {
	a := r.asset(name)
	if a == nil {
		return nil, "", fmt.Errorf("%s fehlt im Release %s", name, r.Tag)
	}
	want := r.sums[name]
	if want == "" {
		return nil, "", fmt.Errorf("%s steht nicht in SHA256SUMS", name)
	}
	b, err := u.get(a.URL, maxDownload)
	if err != nil {
		return nil, "", err
	}
	sum := sha256.Sum256(b)
	if got := hex.EncodeToString(sum[:]); got != want {
		return nil, "", fmt.Errorf("%s: Prüfsumme falsch (checksum mismatch)", name)
	}
	return b, want, nil
}

// ----------------------------------------------------------------------------------------
// Addons (catalog, status and install/remove: catalog.go)
// ----------------------------------------------------------------------------------------

var tocVersionRe = regexp.MustCompile(`(?m)^##\s*Version:\s*(\S+)`)

func tocVersion(b []byte) string {
	if m := tocVersionRe.FindSubmatch(b); m != nil {
		return strings.TrimSpace(string(m[1]))
	}
	return ""
}

// NewerVersion reports whether dotted version a is higher than b ("1.10.0" > "1.9.2").
func NewerVersion(a, b string) bool {
	pa, pb := strings.Split(a, "."), strings.Split(b, ".")
	for i := 0; i < max(len(pa), len(pb)); i++ {
		var x, y int
		if i < len(pa) {
			x, _ = strconv.Atoi(strings.TrimLeft(pa[i], "v"))
		}
		if i < len(pb) {
			y, _ = strconv.Atoi(strings.TrimLeft(pb[i], "v"))
		}
		if x != y {
			return x > y
		}
	}
	return false
}

// checkAddonZip: every entry lies inside <name>/, no absolute paths, no "..", and
// <name>/<name>.toc exists. Returns the TOC version.
func checkAddonZip(zr *zip.Reader, name string) (string, error) {
	ver, toc := "", false
	for _, f := range zr.File {
		p := strings.ReplaceAll(f.Name, `\`, "/")
		if strings.HasPrefix(p, "/") || strings.Contains(p, ":") || path.Clean(p) != strings.TrimSuffix(p, "/") ||
			strings.HasPrefix(path.Clean(p), "../") || !strings.HasPrefix(p, name+"/") {
			return "", fmt.Errorf("unerwarteter Pfad im Zip: %q", f.Name)
		}
		if f.Mode()&os.ModeSymlink != 0 {
			return "", fmt.Errorf("Symlink im Zip: %q", f.Name)
		}
		if p == name+"/"+name+".toc" {
			rc, err := f.Open()
			if err != nil {
				return "", err
			}
			b, _ := io.ReadAll(io.LimitReader(rc, 1<<20))
			rc.Close()
			ver, toc = tocVersion(b), true
		}
	}
	if !toc {
		return "", fmt.Errorf("%s.toc fehlt im Zip", name)
	}
	return ver, nil
}

func installAddon(zr *zip.Reader, wow, addons, name, dir string, exists bool) error {
	root := filepath.Join(filepath.Dir(addons), ".questbond-update")
	if err := os.MkdirAll(root, 0o755); err != nil {
		return err
	}
	tmp, err := os.MkdirTemp(root, name+"-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	for _, f := range zr.File {
		target := filepath.Join(tmp, filepath.FromSlash(strings.ReplaceAll(f.Name, `\`, "/")))
		if f.FileInfo().IsDir() {
			if err := os.MkdirAll(target, 0o755); err != nil {
				return err
			}
			continue
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return err
		}
		rc, err := f.Open()
		if err != nil {
			return err
		}
		out, err := os.OpenFile(target, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
		if err == nil {
			_, err = io.Copy(out, io.LimitReader(rc, maxDownload))
			if cerr := out.Close(); err == nil {
				err = cerr
			}
		}
		rc.Close()
		if err != nil {
			return err
		}
	}
	fresh := filepath.Join(tmp, name)
	final := filepath.Join(addons, name)
	if exists {
		old := filepath.Join(tmp, "old")
		if err := os.Rename(dir, old); err != nil {
			return fmt.Errorf("alter Ordner gesperrt (WoW offen?): %w", err)
		}
		if err := os.Rename(fresh, final); err != nil {
			_ = os.Rename(old, dir)
			return err
		}
		return nil
	}
	return os.Rename(fresh, final)
}

// ----------------------------------------------------------------------------------------
// The app itself
// ----------------------------------------------------------------------------------------

// appAsset: release file of the app for this system, and the file inside it (mac: zip).
func appAsset(goos string) (asset, inner string) {
	switch goos {
	case "windows":
		return "QuestbondLauncher.exe", ""
	case "darwin":
		return "QuestbondLauncher-mac.zip", "QuestbondLauncher-mac"
	}
	return "", ""
}

var launcherVersionRe = regexp.MustCompile(`^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$`)

func pendingPath(exe string) string { return exe + ".new" }

// DownloadApp puts a newer app next to the running one (<exe>.new plus <exe>.new.sha256).
// Returns the staged launcher version, including one downloaded by an earlier check.
func (u *Updater) DownloadApp(c *Catalog, goos string) (string, error) {
	asset, inner := appAsset(goos)
	version := c.LauncherVersion
	if u.Exe == "" || asset == "" || c.rel.asset(asset) == nil || !launcherVersionRe.MatchString(version) || !NewerVersion(version, Version) {
		return "", nil
	}
	p := pendingPath(u.Exe)
	if b, err := os.ReadFile(p + ".ver"); err == nil && string(b) == version {
		if _, err := os.Stat(p); err == nil {
			return version, nil
		}
	}
	b, _, err := u.download(c.rel, asset)
	if err != nil {
		return "", err
	}
	if inner != "" {
		zr, err := zip.NewReader(bytes.NewReader(b), int64(len(b)))
		if err != nil {
			return "", err
		}
		b = nil
		for _, f := range zr.File {
			if f.Name == inner {
				rc, err := f.Open()
				if err != nil {
					return "", err
				}
				b, err = io.ReadAll(io.LimitReader(rc, maxDownload))
				rc.Close()
				if err != nil {
					return "", err
				}
			}
		}
		if b == nil {
			return "", fmt.Errorf("%s fehlt in %s", inner, asset)
		}
	}
	sum := sha256.Sum256(b)
	if err := os.WriteFile(p, b, 0o755); err != nil {
		return "", fmt.Errorf("App-Update nicht speicherbar (Ordner schreibgeschützt?): %w", err)
	}
	_ = os.WriteFile(p+".sha256", []byte(hex.EncodeToString(sum[:])), 0o644)
	_ = os.WriteFile(p+".ver", []byte(version), 0o644)
	u.Log(fmt.Sprintf("App %s geladen, wird beim nächsten Start installiert", version))
	return version, nil
}

// ApplyPendingApp swaps <exe>.new in (old one becomes <exe>.old). Called at start, before
// anything else runs. Returns true if the caller should start exe again and exit.
// A .new whose checksum does not match is deleted.
func ApplyPendingApp(exe string) (bool, error) {
	_ = os.Remove(exe + ".old") // left over from the last swap
	p := pendingPath(exe)
	b, err := os.ReadFile(p)
	if err != nil {
		return false, nil
	}
	want, _ := os.ReadFile(p + ".sha256")
	sum := sha256.Sum256(b)
	cleanup := func() { os.Remove(p); os.Remove(p + ".sha256"); os.Remove(p + ".ver") }
	if hex.EncodeToString(sum[:]) != strings.TrimSpace(string(want)) {
		cleanup()
		return false, errors.New("App-Update verworfen: Prüfsumme falsch")
	}
	if err := os.Rename(exe, exe+".old"); err != nil {
		return false, err
	}
	if err := os.Rename(p, exe); err != nil {
		_ = os.Rename(exe+".old", exe)
		return false, err
	}
	_ = os.Chmod(exe, 0o755)
	cleanup()
	return true, nil
}
