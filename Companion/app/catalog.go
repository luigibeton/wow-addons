package main

// Addon catalog of a release (addons.json, written by release.yml from the TOCs and
// CHANGELOGs) and what the launcher does with it: status per addon, install, update, remove.
//
// Rules: only folders named in the catalog are written, and only with a valid name; a folder
// with .git in it (a developer checkout) or a symlink is never touched; installing is atomic
// (unpack into Interface/.questbond-update/<tmp>, then two renames, rollback on error);
// every zip is checked against SHA256SUMS and the catalog's sha256 and may only contain
// <Name>/… entries.

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

type CatalogAddon struct {
	Name      string `json:"name"`  // folder in Interface/AddOns
	Title     string `json:"title"` // shown name
	Notes     string `json:"notes"`
	NotesDE   string `json:"notes_de"`
	Version   string `json:"version"`
	Changelog string `json:"changelog"`
	File      string `json:"file"` // release asset, e.g. "Questbond.zip"
	SHA256    string `json:"sha256"`
	Size      int64  `json:"size"`
}

type Catalog struct {
	Release         string         `json:"release"`
	LauncherVersion string         `json:"launcher_version"`
	Addons          []CatalogAddon `json:"addons"`
	rel             *Release
}

var addonNameRe = regexp.MustCompile(`^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$`)

// Catalog reads addons.json of the release. A release without it (v0.6.0) gets a catalog
// built from the zips of ManagedAddons (version from the TOC inside).
func (u *Updater) Catalog(r *Release) (*Catalog, error) {
	c := &Catalog{Release: r.Tag, rel: r}
	if r.asset("addons.json") != nil {
		b, _, err := u.download(r, "addons.json")
		if err != nil {
			return nil, err
		}
		var raw Catalog
		if err := json.Unmarshal(b, &raw); err != nil {
			return nil, fmt.Errorf("addons.json: %w", err)
		}
		c.LauncherVersion = raw.LauncherVersion
		seen := map[string]bool{}
		for _, a := range raw.Addons {
			if !addonNameRe.MatchString(a.Name) || strings.EqualFold(a.Name, "QuestbondData") || seen[strings.ToLower(a.Name)] {
				return nil, fmt.Errorf("addons.json: ungültiger Name %q", a.Name)
			}
			seen[strings.ToLower(a.Name)] = true
			if a.File == "" || r.asset(a.File) == nil || len(a.SHA256) != 64 {
				return nil, fmt.Errorf("addons.json: %s ohne Datei oder Prüfsumme", a.Name)
			}
			if r.sums[a.File] != strings.ToLower(a.SHA256) {
				return nil, fmt.Errorf("addons.json: Prüfsumme von %s passt nicht zu SHA256SUMS", a.File)
			}
			if a.Title == "" {
				a.Title = a.Name
			}
			c.Addons = append(c.Addons, a)
		}
		return c, nil
	}
	for _, name := range ManagedAddons {
		file := name + ".zip"
		if r.asset(file) == nil {
			continue
		}
		b, sum, err := u.download(r, file)
		if err != nil {
			return nil, err
		}
		zr, err := zip.NewReader(bytes.NewReader(b), int64(len(b)))
		if err != nil {
			return nil, err
		}
		ver, err := checkAddonZip(zr, name)
		if err != nil {
			return nil, err
		}
		toc := string(zipFile(zr, name+"/"+name+".toc"))
		title := tocField(toc, "Title")
		if title == "" {
			title = name
		}
		log := strings.TrimSpace(string(zipFile(zr, name+"/CHANGELOG.md")))
		if i := strings.Index(log[min(len(log), 1):], "\n# "); i >= 0 {
			log = strings.TrimSpace(log[:i+1])
		}
		c.Addons = append(c.Addons, CatalogAddon{Name: name, Title: title, Notes: tocField(toc, "Notes"),
			NotesDE: tocField(toc, "Notes-deDE"), Version: ver, Changelog: log, File: file, SHA256: sum, Size: int64(len(b))})
	}
	return c, nil
}

func tocField(toc, key string) string {
	m := regexp.MustCompile(`(?m)^##\s*` + regexp.QuoteMeta(key) + `:\s*(.+?)\s*$`).FindStringSubmatch(toc)
	if m == nil {
		return ""
	}
	return m[1]
}

// zipFile returns one file of the zip (max. 1 MB), or nil.
func zipFile(zr *zip.Reader, name string) []byte {
	for _, f := range zr.File {
		if f.Name == name {
			rc, err := f.Open()
			if err != nil {
				return nil
			}
			defer rc.Close()
			b, _ := io.ReadAll(io.LimitReader(rc, 1<<20))
			return b
		}
	}
	return nil
}

func (c *Catalog) Find(name string) *CatalogAddon {
	if c == nil {
		return nil
	}
	for i := range c.Addons {
		if strings.EqualFold(c.Addons[i].Name, name) {
			return &c.Addons[i]
		}
	}
	return nil
}

// Addon states.
const (
	StMissing = "missing" // not installed
	StCurrent = "current" // installed, same version as the catalog
	StUpdate  = "update"  // installed, older than the catalog
	StNewer   = "newer"   // installed version is higher (never downgraded)
	StDev     = "dev"     // developer checkout or symlink: never touched
)

type AddonStatus struct {
	CatalogAddon
	Installed string `json:"installed"` // installed TOC version ("" = none)
	State     string `json:"state"`
	New       bool   `json:"new"` // not installed and new in the catalog since the user last looked
}

func addonsDir(wow string) string { return findFolder(findFolder(wow, "Interface"), "AddOns") }

// localState looks at Interface/AddOns/<name>.
func localState(wow, name string) (dir string, exists, dev bool, ver string) {
	dir = findFolder(addonsDir(wow), name)
	fi, err := os.Lstat(dir)
	if err != nil {
		return dir, false, false, ""
	}
	if fi.Mode()&os.ModeSymlink != 0 || !fi.IsDir() {
		return dir, true, true, ""
	}
	if _, err := os.Stat(filepath.Join(dir, ".git")); err == nil {
		dev = true
	}
	toc, _ := os.ReadFile(filepath.Join(dir, filepath.Base(dir)+".toc"))
	if len(toc) == 0 {
		toc, _ = os.ReadFile(filepath.Join(dir, name+".toc"))
	}
	return dir, true, dev, tocVersion(toc)
}

// Status of every catalog addon in the WoW folder.
func (c *Catalog) Status(wow string) []AddonStatus {
	var out []AddonStatus
	if c == nil {
		return out
	}
	for _, a := range c.Addons {
		_, exists, dev, ver := localState(wow, a.Name)
		s := AddonStatus{CatalogAddon: a, Installed: ver}
		switch {
		case !exists:
			s.State = StMissing
		case dev:
			s.State = StDev
		case ver == "" || NewerVersion(a.Version, ver):
			s.State = StUpdate
		case NewerVersion(ver, a.Version):
			s.State = StNewer
		default:
			s.State = StCurrent
		}
		out = append(out, s)
	}
	return out
}

// Install installs or replaces one catalog addon (also used for updates).
func (u *Updater) Install(c *Catalog, name string) (string, error) {
	a := c.Find(name)
	if a == nil {
		return "", fmt.Errorf("%s steht nicht im Katalog", name)
	}
	if !IsWoWDir(u.WoW) {
		return "", errors.New("WoW-Ordner unbekannt")
	}
	addons := addonsDir(u.WoW)
	if err := os.MkdirAll(addons, 0o755); err != nil {
		return "", err
	}
	dir, exists, dev, _ := localState(u.WoW, a.Name)
	if dev {
		return "", fmt.Errorf("%s ist ein Entwicklerordner (.git oder Verknüpfung), bleibt unangetastet", a.Name)
	}
	b, sum, err := u.download(c.rel, a.File)
	if err != nil {
		return "", err
	}
	if sum != strings.ToLower(a.SHA256) {
		return "", fmt.Errorf("%s: Prüfsumme passt nicht zum Katalog", a.File)
	}
	zr, err := zip.NewReader(bytes.NewReader(b), int64(len(b)))
	if err != nil {
		return "", err
	}
	ver, err := checkAddonZip(zr, a.Name)
	if err != nil {
		return "", err
	}
	if err := installAddon(zr, u.WoW, addons, a.Name, dir, exists); err != nil {
		return "", err
	}
	u.Log(fmt.Sprintf("%s %s installiert", a.Name, ver))
	return ver, nil
}

// Remove deletes a catalog addon's folder (moved out first, so it is gone at once).
func (u *Updater) Remove(c *Catalog, name string) error {
	a := c.Find(name)
	if a == nil {
		return fmt.Errorf("%s steht nicht im Katalog", name)
	}
	dir, exists, dev, _ := localState(u.WoW, a.Name)
	if !exists {
		return nil
	}
	if dev {
		return fmt.Errorf("%s ist ein Entwicklerordner, bleibt unangetastet", a.Name)
	}
	root := filepath.Join(filepath.Dir(addonsDir(u.WoW)), ".questbond-update")
	if err := os.MkdirAll(root, 0o755); err != nil {
		return err
	}
	tmp, err := os.MkdirTemp(root, a.Name+"-del-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	if err := os.Rename(dir, filepath.Join(tmp, "old")); err != nil {
		return fmt.Errorf("Ordner gesperrt (WoW offen?): %w", err)
	}
	u.Log(fmt.Sprintf("%s entfernt", a.Name))
	if strings.EqualFold(a.Name, "Questbond") {
		// QuestbondData (written by the sync) is useless without Questbond.
		if d, ok, dev, _ := localState(u.WoW, "QuestbondData"); ok && !dev {
			if os.Rename(d, filepath.Join(tmp, "data")) == nil {
				u.Log("QuestbondData entfernt")
			}
		}
	}
	return nil
}

// AutoUpdate updates installed addons with a newer catalog version. A missing addon is only
// installed with installMissing (the explicit "-once -update" of the command line); the
// launcher never installs a missing addon by itself, only after a click on "Install"
// (exception: Takeover). Returns "Name Version" of what it installed.
func (u *Updater) AutoUpdate(c *Catalog, installMissing bool) ([]string, error) {
	var done []string
	var firstErr error
	for _, s := range c.Status(u.WoW) {
		if s.State == StUpdate || (installMissing && s.State == StMissing) {
			v, err := u.Install(c, s.Name)
			if err != nil {
				u.Log(fmt.Sprintf("%s: %v", s.Name, err))
				if firstErr == nil {
					firstErr = fmt.Errorf("%s: %w", s.Name, err)
				}
				continue
			}
			done = append(done, s.Name+" "+v)
		}
	}
	return done, firstErr
}

// Takeover is the only case in which the launcher installs an addon by itself: Questbond is
// not installed, but its predecessor Hearthbound or GruppenStand is (ours, no developer
// checkout). Whoever had it wants Questbond; the cleanup then removes the old addon. Returns
// the old addon's name and the installed version ("" = nothing to do).
func (u *Updater) Takeover(c *Catalog) (old, ver string, err error) {
	if c.Find("Questbond") == nil || !IsWoWDir(u.WoW) {
		return "", "", nil
	}
	if _, exists, _, _ := localState(u.WoW, "Questbond"); exists {
		return "", "", nil
	}
	old = OldQuestbond(u.WoW)
	if old == "" {
		return "", "", nil
	}
	ver, err = u.Install(c, "Questbond")
	if err == nil {
		u.Log(fmt.Sprintf("Questbond ersetzt %s (Nachfolger, automatisch installiert)", old))
	}
	return old, ver, err
}

// QuestbondInstalled: the Questbond folder is there (also a developer checkout). Only then the
// launcher syncs and writes QuestbondData.
func QuestbondInstalled(wow string) bool {
	if !IsWoWDir(wow) {
		return false
	}
	_, exists, _, _ := localState(wow, "Questbond")
	return exists
}
