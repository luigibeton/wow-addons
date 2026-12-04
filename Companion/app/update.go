package main

// Launcher part: installs and updates the addons Questbond and TankList from the newest
// GitHub release of luigibeton/wow-addons (public, no token), and downloads a new version of
// the app itself, which is swapped in at the next start. Every download is checked against
// SHA256SUMS of the same release.
//
// Rules: only the folders named in ManagedAddons are ever written; a folder with .git in it
// (a developer checkout) or a symlink is never touched; an installed addon with a higher
// TOC version is never downgraded. Installing is atomic: unpack into
// Interface/.questbond-update/<tmp>, then two renames (old out, new in, rollback on error).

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
	"runtime"
	"strconv"
	"strings"
	"time"
)

const DefaultReleaseAPI = "https://api.github.com/repos/luigibeton/wow-addons/releases/latest"

// ManagedAddons are the only folders in Interface/AddOns the app installs or replaces.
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

// Version of the release ("v0.6.0" -> "0.6.0").
func (r *Release) Version() string { return strings.TrimPrefix(r.Tag, "v") }

type Updater struct {
	API       string
	HTTP      *http.Client
	WoW       string
	StatePath string // installed.json: which release file is installed where
	Exe       string // path of the running app (self-update); "" = no self-update
	Log       func(string)
}

func NewUpdater(api, wow, statePath, exe string) *Updater {
	if api == "" {
		api = DefaultReleaseAPI
	}
	return &Updater{API: api, HTTP: &http.Client{Timeout: 60 * time.Second}, WoW: wow,
		StatePath: statePath, Exe: exe, Log: func(string) {}}
}

func (u *Updater) get(url string, limit int64) ([]byte, error) {
	req, err := http.NewRequest("GET", url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "Questbond-Companion/"+Version)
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

// Latest fetches the newest release and its SHA256SUMS.
func (u *Updater) Latest() (*Release, error) {
	b, err := u.get(u.API, 4<<20)
	if err != nil {
		return nil, err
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
// Addons
// ----------------------------------------------------------------------------------------

type updateState struct {
	Addons map[string]string `json:"addons"` // "<AddOns dir>|<addon>" -> sha256 of the installed zip
}

func (u *Updater) loadState() updateState {
	var s updateState
	if b, err := os.ReadFile(u.StatePath); err == nil {
		_ = json.Unmarshal(b, &s)
	}
	if s.Addons == nil {
		s.Addons = map[string]string{}
	}
	return s
}

func (u *Updater) saveState(s updateState) {
	if u.StatePath == "" {
		return
	}
	_ = os.MkdirAll(filepath.Dir(u.StatePath), 0o700)
	b, _ := json.MarshalIndent(s, "", "  ")
	_ = os.WriteFile(u.StatePath, b, 0o600)
}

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

// UpdateAddons installs missing addons and replaces outdated ones. Returns "Name Version"
// of every addon it installed.
func (u *Updater) UpdateAddons(r *Release) ([]string, error) {
	addons := findFolder(findFolder(u.WoW, "Interface"), "AddOns")
	if !IsWoWDir(u.WoW) {
		return nil, errors.New("WoW-Ordner unbekannt")
	}
	if err := os.MkdirAll(addons, 0o755); err != nil {
		return nil, err
	}
	st := u.loadState()
	var done []string
	var firstErr error
	for _, name := range ManagedAddons {
		v, err := u.updateAddon(r, addons, name, &st)
		if err != nil {
			u.Log(fmt.Sprintf("%s: %v", name, err))
			if firstErr == nil {
				firstErr = fmt.Errorf("%s: %w", name, err)
			}
		} else if v != "" {
			done = append(done, name+" "+v)
		}
	}
	u.saveState(st)
	return done, firstErr
}

func (u *Updater) updateAddon(r *Release, addons, name string, st *updateState) (string, error) {
	zipName := name + ".zip"
	if r.asset(zipName) == nil {
		return "", nil // this release does not carry the addon
	}
	key := addons + "|" + name
	dir := findFolder(addons, name)
	fi, err := os.Lstat(dir)
	exists := err == nil
	if exists {
		if fi.Mode()&os.ModeSymlink != 0 || !fi.IsDir() {
			return "", nil // not ours (symlink to a checkout, or a file)
		}
		if _, err := os.Stat(filepath.Join(dir, ".git")); err == nil {
			return "", nil // developer checkout
		}
		if st.Addons[key] == r.sums[zipName] {
			return "", nil // this release file is installed already
		}
	}
	b, sum, err := u.download(r, zipName)
	if err != nil {
		return "", err
	}
	zr, err := zip.NewReader(bytes.NewReader(b), int64(len(b)))
	if err != nil {
		return "", err
	}
	newVer, err := checkAddonZip(zr, name)
	if err != nil {
		return "", err
	}
	if exists {
		old, _ := os.ReadFile(filepath.Join(dir, name+".toc"))
		if have := tocVersion(old); have != "" && NewerVersion(have, newVer) {
			u.Log(fmt.Sprintf("%s %s ist neuer als %s im Release, bleibt", name, have, newVer))
			st.Addons[key] = sum
			return "", nil
		}
	}
	if err := installAddon(zr, u.WoW, addons, name, dir, exists); err != nil {
		return "", err
	}
	st.Addons[key] = sum
	u.Log(fmt.Sprintf("%s %s installiert", name, newVer))
	return newVer, nil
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
func appAsset() (asset, inner string) {
	switch runtime.GOOS {
	case "windows":
		return "Questbond.exe", ""
	case "darwin":
		return "Questbond-mac.zip", "Questbond-mac"
	}
	return "", ""
}

func pendingPath(exe string) string { return exe + ".new" }

// DownloadApp puts a newer app next to the running one (<exe>.new plus <exe>.new.sha256).
// Returns the new version, or "" if there is nothing to do.
func (u *Updater) DownloadApp(r *Release) (string, error) {
	asset, inner := appAsset()
	if u.Exe == "" || asset == "" || r.asset(asset) == nil || !NewerVersion(r.Version(), Version) {
		return "", nil
	}
	if b, err := os.ReadFile(pendingPath(u.Exe) + ".ver"); err == nil && string(b) == r.Version() {
		return "", nil // already downloaded
	}
	b, _, err := u.download(r, asset)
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
	p := pendingPath(u.Exe)
	if err := os.WriteFile(p, b, 0o755); err != nil {
		return "", fmt.Errorf("App-Update nicht speicherbar (Ordner schreibgeschützt?): %w", err)
	}
	_ = os.WriteFile(p+".sha256", []byte(hex.EncodeToString(sum[:])), 0o644)
	_ = os.WriteFile(p+".ver", []byte(r.Version()), 0o644)
	u.Log(fmt.Sprintf("App %s geladen, wird beim nächsten Start installiert", r.Version()))
	return r.Version(), nil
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
