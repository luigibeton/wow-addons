package main

// Everything about the WoW folder: finding it, reading Questbond's SavedVariables,
// writing the QuestbondData addon.

import (
	"bytes"
	"errors"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"
)

const ownerDefault = `D:\Gaming\World of Warcraft\_forever_`
const flavor = "_forever_"

// IsWoWDir: a flavor folder (…\World of Warcraft\_forever_) has WTF or Interface.
func IsWoWDir(dir string) bool {
	if dir == "" {
		return false
	}
	for _, sub := range []string{"WTF", "Interface"} {
		if st, err := os.Stat(filepath.Join(dir, sub)); err == nil && st.IsDir() {
			return true
		}
	}
	return false
}

// NormalizeWoWDir accepts the flavor folder or the World of Warcraft root.
func NormalizeWoWDir(dir string) string {
	dir = strings.Trim(strings.TrimSpace(dir), `"`)
	if dir == "" {
		return ""
	}
	if strings.EqualFold(filepath.Base(dir), flavor) {
		return dir
	}
	if st, err := os.Stat(filepath.Join(dir, flavor)); err == nil && st.IsDir() {
		return filepath.Join(dir, flavor)
	}
	return dir
}

var regPath = regexp.MustCompile(`(?i)(InstallPath|GamePath)\s+REG_SZ\s+(.+)`)

func registryCandidates() []string {
	if runtime.GOOS != "windows" {
		return nil
	}
	var out []string
	for _, key := range []string{
		`HKLM\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft`,
		`HKLM\SOFTWARE\Blizzard Entertainment\World of Warcraft`,
	} {
		b, err := exec.Command("reg", "query", key).Output()
		if err != nil {
			continue
		}
		for _, m := range regPath.FindAllStringSubmatch(string(b), -1) {
			p := strings.TrimRight(strings.TrimSpace(m[2]), `\/`)
			// InstallPath points to …\World of Warcraft\_retail_ (or another flavor).
			if strings.HasPrefix(filepath.Base(p), "_") {
				p = filepath.Dir(p)
			}
			out = append(out, filepath.Join(p, flavor))
		}
	}
	return out
}

// FindWoW tries the owner's default, the registry, common folders and the program's own
// location. Returns "" if nothing was found.
func FindWoW() string {
	cands := []string{ownerDefault}
	cands = append(cands, registryCandidates()...)
	if runtime.GOOS == "windows" {
		subs := []string{`World of Warcraft`, `Program Files (x86)\World of Warcraft`, `Program Files\World of Warcraft`,
			`Games\World of Warcraft`, `Gaming\World of Warcraft`, `Spiele\World of Warcraft`, `Blizzard\World of Warcraft`,
			`Battle.net\World of Warcraft`, `Program Files (x86)\Battle.net\World of Warcraft`}
		for d := 'C'; d <= 'Z'; d++ {
			if _, err := os.Stat(string(d) + `:\`); err != nil {
				continue
			}
			for _, s := range subs {
				cands = append(cands, string(d)+`:\`+s+`\`+flavor)
			}
		}
	} else {
		home, _ := os.UserHomeDir()
		cands = append(cands, "/Applications/World of Warcraft/"+flavor, filepath.Join(home, "Applications/World of Warcraft", flavor))
	}
	if exe, err := os.Executable(); err == nil {
		for d := filepath.Dir(exe); d != filepath.Dir(d); d = filepath.Dir(d) {
			cands = append(cands, d, filepath.Join(d, flavor))
		}
	}
	for _, c := range cands {
		if runtime.GOOS != "windows" && strings.Contains(c, `\`) {
			continue
		}
		if IsWoWDir(c) {
			return c
		}
	}
	return ""
}

// ----------------------------------------------------------------------------------------
// SavedVariables
// ----------------------------------------------------------------------------------------

type Account struct {
	Name   string
	SVPath string
}

func Accounts(wow string) []Account {
	base := filepath.Join(wow, "WTF", "Account")
	entries, _ := os.ReadDir(base)
	var out []Account
	for _, e := range entries {
		if !e.IsDir() || strings.EqualFold(e.Name(), "SavedVariables") {
			continue
		}
		out = append(out, Account{Name: e.Name(), SVPath: filepath.Join(base, e.Name(), "SavedVariables", "Questbond.lua")})
	}
	return out
}

// MigrateSavedVariables copies an account's Hearthbound.lua (the addon's name in 0.4-0.5) to
// Questbond.lua once, renaming HearthboundDB to QuestbondDB, so the group list, the own
// characters and the tracker position carry over. The client itself cannot do this: it only
// loads Hearthbound.lua while the old Hearthbound addon is installed. Nothing happens if
// Questbond.lua already exists; the old file stays. Returns true if it copied.
func MigrateSavedVariables(acc Account) bool {
	if _, err := os.Stat(acc.SVPath); err == nil || !os.IsNotExist(err) {
		return false
	}
	b, err := os.ReadFile(filepath.Join(filepath.Dir(acc.SVPath), "Hearthbound.lua"))
	if err != nil {
		return false
	}
	out := oldDBName.ReplaceAll(b, []byte("${1}QuestbondDB${2}"))
	if string(out) == string(b) {
		return false
	}
	return os.WriteFile(acc.SVPath, out, 0o644) == nil
}

var oldDBName = regexp.MustCompile(`(?m)^(\s*)HearthboundDB(\s*=)`)

// Snapshot of one character in Questbond's wire format (Core.EncodeFull).
type Snapshot struct {
	Name string
	V    int
	Wire string
}

func b36(f float64) string {
	n := int64(math.Floor(f))
	if n < 0 {
		n = 0
	}
	return strconv.FormatInt(n, 36)
}

// EncodeFull mirrors Core.EncodeFull: S char v h t lvl map race class fac log q
func EncodeFull(name string, st *Table) string {
	return strings.Join([]string{"S", name, b36(st.Num("v")), st.Str("h"), b36(st.Num("t")), b36(st.Num("lvl")),
		b36(st.Num("map")), b36(st.Num("race")), b36(st.Num("class")), st.Str("fac"), st.Str("log"), st.Str("q")}, "\t")
}

var fieldOK = regexp.MustCompile(`^[0-9a-z.:]*$`)

// foldName compares character names across spellings: "Luigi Beton", "Luigi-Beton",
// "luigi-beton" and "Bert-Die Aldor" / "Bert-DieAldor" all fold to the same text.
func foldName(s string) string {
	return strings.ToLower(strings.NewReplacer(" ", "", "-", "").Replace(s))
}

// characterDirs lists the folded names of the per-character folders of an account
// (WTF/Account/<ACC>/<Realm>/<Name>/). Retail: realm "Die Aldor", folder "Zed" ->
// "Zed-DieAldor". WoW Forever: realm folder "93", folder "Luigi-Beton" for "Luigi Beton"
// (the realm APIs return nothing there, so the key is the name alone).
func characterDirs(wow, account string) map[string]bool {
	out := map[string]bool{}
	base := filepath.Join(wow, "WTF", "Account", account)
	realms, _ := os.ReadDir(base)
	for _, r := range realms {
		if !r.IsDir() || strings.EqualFold(r.Name(), "SavedVariables") {
			continue
		}
		chars, _ := os.ReadDir(filepath.Join(base, r.Name()))
		for _, c := range chars {
			if c.IsDir() {
				out[foldName(c.Name())] = true
				out[foldName(c.Name()+"-"+r.Name())] = true
			}
		}
	}
	return out
}

// OwnSnapshots reads one account's Questbond.lua and returns the snapshots of the
// characters played on this account (db.own, written by the addon since 0.2.0, plus the
// per-character folders as a fallback).
func OwnSnapshots(wow string, acc Account) ([]Snapshot, error) {
	src, err := os.ReadFile(acc.SVPath)
	if err != nil {
		return nil, err
	}
	vars, err := ParseSavedVariables(string(src))
	if err != nil {
		return nil, err
	}
	db, _ := vars["QuestbondDB"].(*Table)
	if db == nil {
		return nil, nil
	}
	own := characterDirs(wow, acc.Name)
	if o := db.Sub("own"); o != nil {
		for k := range o.Hash {
			own[foldName(k)] = true
		}
	}
	var out []Snapshot
	chars := db.Sub("chars")
	if chars == nil {
		return nil, nil
	}
	for name, v := range chars.Hash {
		st, _ := v.(*Table)
		if st == nil || !own[foldName(name)] || st.Num("v") < 1 || st.Str("h") == "" {
			continue
		}
		if !fieldOK.MatchString(st.Str("q")) || !fieldOK.MatchString(st.Str("log")) || strings.ContainsAny(name+st.Str("fac"), "\t\n") {
			continue
		}
		out = append(out, Snapshot{Name: name, V: int(st.Num("v")), Wire: EncodeFull(name, st)})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out, nil
}

// ----------------------------------------------------------------------------------------
// QuestbondData addon
// ----------------------------------------------------------------------------------------

func findFolder(parent, name string) string {
	entries, _ := os.ReadDir(parent)
	for _, e := range entries {
		if e.IsDir() && strings.EqualFold(e.Name(), name) {
			return filepath.Join(parent, e.Name())
		}
	}
	return filepath.Join(parent, name)
}

var interfaceRe = regexp.MustCompile(`(?m)^##\s*Interface:\s*([0-9, ]+)`)

func interfaceVersion(addons string) string {
	b, err := os.ReadFile(filepath.Join(findFolder(addons, "Questbond"), "Questbond.toc"))
	if err == nil {
		if m := interfaceRe.FindSubmatch(b); m != nil {
			return strings.TrimSpace(string(m[1]))
		}
	}
	return "16001"
}

func DataDir(wow string) string {
	return findFolder(findFolder(findFolder(wow, "Interface"), "AddOns"), "QuestbondData")
}

func writeIfChanged(path string, data []byte) (bool, error) {
	if old, err := os.ReadFile(path); err == nil && bytes.Equal(old, data) {
		return false, nil
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return false, err
	}
	return true, os.Rename(tmp, path)
}

// RenderData builds Data.lua. Sorted, so unchanged content gives identical bytes.
func RenderData(snaps map[string]string, t time.Time) []byte {
	names := make([]string, 0, len(snaps))
	for n := range snaps {
		names = append(names, n)
	}
	sort.Strings(names)
	var b bytes.Buffer
	b.WriteString("-- Written by the Questbond Companion. Do not edit.\n")
	fmt.Fprintf(&b, "QuestbondData = {\n  t = %d,\n  chars = {\n", t.Unix())
	for _, n := range names {
		fmt.Fprintf(&b, "    [%s] = %s,\n", LuaQuote(n), LuaQuote(snaps[n]))
	}
	b.WriteString("  },\n}\n")
	return b.Bytes()
}

// WriteData writes the addon folder (toc + Data.lua). Data.lua keeps its old timestamp
// when the states did not change, so the file is only rewritten on real news.
func WriteData(wow string, snaps map[string]string, now time.Time) (bool, error) {
	addons := findFolder(findFolder(wow, "Interface"), "AddOns")
	if st, err := os.Stat(addons); err != nil || !st.IsDir() {
		return false, errors.New("Interface/AddOns fehlt (missing): " + addons)
	}
	dir := DataDir(wow)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return false, err
	}
	toc := fmt.Sprintf("## Interface: %s\n## Title: Questbond Data\n"+
		"## Notes: Written by the Questbond Companion. Friends' quest progress for Questbond.\n"+
		"## Notes-deDE: Wird von Questbond Companion geschrieben. Quest-Stände der Freunde für Questbond.\n"+
		"## Author: Bibi\n## Version: %s\n## DefaultState: Enabled\nData.lua\n", interfaceVersion(addons), Version)
	if _, err := writeIfChanged(filepath.Join(dir, "QuestbondData.toc"), []byte(toc)); err != nil {
		return false, err
	}
	path := filepath.Join(dir, "Data.lua")
	if old, err := os.ReadFile(path); err == nil {
		if bytes.Equal(stripT(old), stripT(RenderData(snaps, now))) {
			return false, nil
		}
	}
	return writeIfChanged(path, RenderData(snaps, now))
}

var tLine = regexp.MustCompile(`(?m)^  t = \d+,$`)

func stripT(b []byte) []byte { return tLine.ReplaceAll(b, nil) }
