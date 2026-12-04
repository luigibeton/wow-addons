package main

// Cleanup of the predecessors Hearthbound (0.4-0.5) and GruppenStand (up to 0.3), run by the
// launcher after the takeover (config at start, SavedVariables in the first sync):
//   - old apps still running (Hearthbound.exe, GruppenStand-App.exe) are ended,
//   - their autostart entries removed,
//   - AddOns/Hearthbound, HearthboundData, GruppenStand, GruppenStandData deleted, but only
//     these names, only if their .toc is ours (title, or author Bibi), never a developer
//     checkout, and only once Questbond is installed,
//   - orphaned SavedVariables (Hearthbound.lua, GruppenStand.lua and .bak) deleted in accounts
//     that already have Questbond.lua and whose old addon folder is gone,
//   - the old config folders %APPDATA%\Hearthbound and \GruppenStand deleted once the new
//     config exists with a group code.
// The old exe itself stays where the user put it (its place is unknown); the window says so.

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

// oldAddons: folder -> titles its .toc may carry.
var oldAddons = []struct {
	name   string
	titles []string
	data   bool // helper addon written by the app (no Questbond needed to remove it)
}{
	{"Hearthbound", []string{"Hearthbound"}, false},
	{"HearthboundData", []string{"Hearthbound Data", "HearthboundData"}, true},
	{"GruppenStand", []string{"GruppenStand"}, false},
	{"GruppenStandData", []string{"GruppenStand Data", "GruppenStandData"}, true},
}

var oldSavedVariables = []struct{ addon, file string }{
	{"Hearthbound", "Hearthbound.lua"},
	{"GruppenStand", "GruppenStand.lua"},
}

var colorCodeRe = regexp.MustCompile(`\|c[0-9a-fA-F]{8}|\|r`)

// isOurOldAddon: the folder's .toc names one of the expected titles, or Bibi as author with
// the folder's name in the title.
func isOurOldAddon(dir, name string, titles []string) bool {
	fi, err := os.Lstat(dir)
	if err != nil || !fi.IsDir() || fi.Mode()&os.ModeSymlink != 0 {
		return false
	}
	if _, err := os.Stat(filepath.Join(dir, ".git")); err == nil {
		return false
	}
	b, err := os.ReadFile(filepath.Join(dir, name+".toc"))
	if err != nil {
		return false
	}
	toc := string(b)
	title := strings.TrimSpace(colorCodeRe.ReplaceAllString(tocField(toc, "Title"), ""))
	for _, t := range titles {
		if strings.EqualFold(title, t) {
			return true
		}
	}
	return strings.EqualFold(tocField(toc, "Author"), "Bibi") &&
		strings.Contains(strings.ToLower(strings.ReplaceAll(title, " ", "")), strings.ToLower(name))
}

// OldQuestbond returns the name of an installed predecessor of Questbond (Hearthbound,
// GruppenStand; ours, no developer checkout), or "".
func OldQuestbond(wow string) string {
	if !IsWoWDir(wow) {
		return ""
	}
	addons := addonsDir(wow)
	for _, a := range oldAddons {
		if !a.data && isOurOldAddon(findFolder(addons, a.name), a.name, a.titles) {
			return a.name
		}
	}
	return ""
}

// removeDir moves the folder out of AddOns first (gone at once for WoW), then deletes it.
func removeDir(dir, trash string) error {
	if err := os.MkdirAll(trash, 0o755); err != nil {
		return err
	}
	tmp, err := os.MkdirTemp(trash, "old-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	return os.Rename(dir, filepath.Join(tmp, "x"))
}

// CleanupOldFiles removes old addons, orphaned SavedVariables and old config folders.
// cfgPath is the launcher's config; old config folders are only touched next to the standard
// one (%APPDATA%\Questbond\config.json), never in portable mode. Returns what it removed.
func CleanupOldFiles(wow, cfgPath string) []string {
	var done []string
	if IsWoWDir(wow) {
		addons := addonsDir(wow)
		trash := filepath.Join(filepath.Dir(addons), ".questbond-update")
		_, haveQB, devQB, _ := localState(wow, "Questbond")
		for _, a := range oldAddons {
			if !a.data && (!haveQB || devQB) {
				continue // keep the old addon until Questbond is there
			}
			dir := findFolder(addons, a.name)
			if !isOurOldAddon(dir, a.name, a.titles) {
				continue
			}
			if removeDir(dir, trash) == nil {
				done = append(done, `Interface\AddOns\`+filepath.Base(dir))
			}
		}
		base := filepath.Join(wow, "WTF", "Account")
		accounts, _ := os.ReadDir(base)
		for _, acc := range accounts {
			if !acc.IsDir() {
				continue
			}
			sv := filepath.Join(base, acc.Name(), "SavedVariables")
			if _, err := os.Stat(filepath.Join(sv, "Questbond.lua")); err != nil {
				continue // not taken over yet: keep the old data
			}
			for _, o := range oldSavedVariables {
				if _, err := os.Lstat(findFolder(addons, o.addon)); err == nil {
					continue // old addon still installed (not ours or kept): its data stays
				}
				for _, f := range []string{o.file, o.file + ".bak"} {
					if os.Remove(filepath.Join(sv, f)) == nil {
						done = append(done, `WTF\Account\`+acc.Name()+`\SavedVariables\`+f)
					}
				}
			}
		}
	}
	if dir := filepath.Dir(cfgPath); strings.EqualFold(filepath.Base(dir), "Questbond") {
		if c := loadConfig(cfgPath); c.Code != "" {
			if _, err := ParseGroupCode(c.Code); err == nil {
				for _, old := range []string{"Hearthbound", "GruppenStand"} {
					p := filepath.Join(filepath.Dir(dir), old)
					if fi, err := os.Lstat(p); err == nil && fi.IsDir() {
						if os.RemoveAll(p) == nil {
							done = append(done, old+" (Einstellungen der alten App)")
						}
					}
				}
			}
		}
	}
	return done
}

// CleanupOld: old processes and autostart entries first (an old app keeps writing its
// data addon), then the files.
func CleanupOld(wow, cfgPath string) []string {
	done := KillOldApps()
	done = append(done, RemoveOldAutostart()...)
	return append(done, CleanupOldFiles(wow, cfgPath)...)
}
