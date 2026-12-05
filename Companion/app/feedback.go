package main

// "Feedback senden": a friend writes a report in the launcher window; the launcher attaches
// what helps to find the bug (versions, OS, the SavedVariables of OUR addons only, the
// TankList /tl debug log), shows all of it, and sends it only after a click on "Senden".
//
// Only members of an allowed group can send. The key comes from the group code:
//   feedback group id = HKDF(code, "feedback-id")[:16] as hex
//   feedback key      = HKDF(code, "feedback")   (not the sync keys; never sent)
// Every request carries x-qb-group, x-qb-device, x-qb-time, x-qb-nonce and
//   x-qb-sig = HMAC-SHA256(key, "qbfb1\n" + path + "\n" + group + "\n" + device + "\n" +
//                          time + "\n" + nonce + "\n" + sha256hex(body)).
// The worker (Companion/feedback) knows the key only for groups on its allow list. The window
// shows the button only after the worker said yes to a signed /v1/hello.
//
// Flow in the window: preview (collect the attachments, nothing is sent) -> prepare (the exact
// request body, shown to the user) -> send (only this POST, from the click on "Senden", talks
// to the worker; a prepared body is sent at most once).

import (
	"bytes"
	"crypto/hkdf"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
)

// DefaultFeedbackServer is the deployed feedback worker (Companion/feedback).
var DefaultFeedbackServer = "https://questbond-feedback.baeblade.workers.dev"

// Limits on the launcher side (the worker checks the same and rejects more).
const (
	fbMaxText       = 8000 // payload v1 (up to 0.8.15); the worker still takes it from old launchers
	fbMaxField      = 1000 // characters of each of the three fields (= LIMITS.maxField)
	fbMaxAttachment = 1024 * 1024 // characters of one text attachment (cut with a note)
	fbMaxShot       = 5 * 1024 * 1024
	// The worker's limits (Companion/feedback/src/index.js LIMITS): checked here first so the
	// friend gets "too large" instead of the worker's bare rejection.
	fbMaxAttachments      = 32
	fbMaxAttachmentsTotal = 3 * 1024 * 1024
	fbMaxBody             = 12 * 1024 * 1024 // = LIMITS.maxBody
)

// Our addons: only their SavedVariables are read for feedback.
var fbAddons = []struct{ Name, Var string }{
	{"Questbond", "QuestbondDB"},
	{"TankList", "TankListDB"},
	{"TavernHoldem", "TavernHoldemDB"},
}

// Folders whose installed version goes into versions.txt.
var fbVersionFolders = []string{"Questbond", "QuestbondData", "TankList", "TavernHoldem"}

type FeedbackKey struct {
	Group string
	key   []byte
}

func NewFeedbackKey(code string) (*FeedbackKey, error) {
	secret, err := ParseGroupCode(code)
	if err != nil {
		return nil, err
	}
	derive := func(info string) []byte {
		k, err := hkdf.Key(sha256.New, secret, hkdfSalt, info, 32)
		if err != nil {
			panic(err)
		}
		return k
	}
	return &FeedbackKey{Group: hex.EncodeToString(derive("feedback-id")[:16]), key: derive("feedback")}, nil
}

func feedbackCanonical(path, group, device, ts, nonce string, body []byte) string {
	sum := sha256.Sum256(body)
	return strings.Join([]string{"qbfb1", path, group, device, ts, nonce, hex.EncodeToString(sum[:])}, "\n")
}

func (k *FeedbackKey) Sign(path, device, ts, nonce string, body []byte) string {
	m := hmac.New(sha256.New, k.key)
	m.Write([]byte(feedbackCanonical(path, k.Group, device, ts, nonce, body)))
	return hex.EncodeToString(m.Sum(nil))
}

func randomHex(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}

var fbClient = &http.Client{Timeout: 90 * time.Second}

// feedbackPost sends one signed request to the worker.
func feedbackPost(server, path, code, device string, body []byte) (*http.Response, error) {
	k, err := NewFeedbackKey(code)
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequest(http.MethodPost, strings.TrimRight(server, "/")+path, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	ts, nonce := strconv.FormatInt(time.Now().Unix(), 10), randomHex(16)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-QB-Group", k.Group)
	req.Header.Set("X-QB-Device", device)
	req.Header.Set("X-QB-Time", ts)
	req.Header.Set("X-QB-Nonce", nonce)
	req.Header.Set("X-QB-Sig", k.Sign(path, device, ts, nonce, body))
	return fbClient.Do(req)
}

// FeedbackAllowed asks the worker whether this group may send feedback (signed /v1/hello).
func FeedbackAllowed(server, code, device string) (bool, error) {
	if _, err := ParseGroupCode(code); err != nil {
		return false, nil
	}
	resp, err := feedbackPost(server, "/v1/hello", code, device, nil)
	if err != nil {
		return false, err
	}
	resp.Body.Close()
	return resp.StatusCode == http.StatusNoContent, nil
}

// SendFeedback posts a prepared report and returns its number (FB-XXXX-XXXX-XXXX-XXXX).
func SendFeedback(server, code, device string, body []byte) (string, error) {
	resp, err := feedbackPost(server, "/v1/feedback", code, device, body)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	var out struct {
		ID string `json:"id"`
	}
	_ = json.NewDecoder(io.LimitReader(resp.Body, 4096)).Decode(&out)
	switch {
	case resp.StatusCode == http.StatusOK && strings.HasPrefix(out.ID, "FB-"):
		return out.ID, nil
	case resp.StatusCode == http.StatusForbidden:
		return "", errors.New("vom Server abgelehnt: Gruppe nicht freigeschaltet oder gesperrt, oder die Uhr dieses Rechners geht falsch / rejected: group not enabled or blocked, or this computer's clock is wrong")
	case resp.StatusCode == http.StatusTooManyRequests:
		return "", errors.New("heute schon zu viele Meldungen, bitte morgen wieder / too many reports today")
	case resp.StatusCode == http.StatusRequestEntityTooLarge:
		return "", errors.New("Meldung zu groß, bitte Anhänge abwählen / report too large")
	}
	return "", fmt.Errorf("Server: HTTP %d", resp.StatusCode)
}

// ----------------------------------------------------------------------------------------
// Attachments
// ----------------------------------------------------------------------------------------

// FeedbackItem is one attachment as the window lists it (all text, all shown).
type FeedbackItem struct {
	ID    string `json:"id"`
	Title string `json:"title"`
	Name  string `json:"name"` // file name on the server
	Text  string `json:"text"`
	Size  int    `json:"size"`
	Note  string `json:"note,omitempty"` // e.g. "3 Felder entfernt"
}

// Redaction of SavedVariables keys: a key is secret when one of its words (split at
// camelCase, digits and every other character) is in this list or starts with "passw". Whole
// words only: "Decoder-Realm" (decoder, realm) or "monkey" stay, "groupCode", "api_key",
// "sessionId", "privateKey" go.
var fbSecretWords = map[string]bool{
	"code": true, "codes": true, "groupcode": true, "token": true, "tokens": true, "secret": true, "secrets": true,
	"pass": true, "pw": true, "pwd": true, "auth": true, "authorization": true, "session": true, "sessions": true,
	"sessionid": true, "cookie": true, "cookies": true, "apikey": true, "key": true, "keys": true, "privatekey": true,
	"hmac": true, "sig": true, "sigs": true, "signature": true, "salt": true, "nonce": true, "psk": true,
	"bearer": true, "credential": true, "credentials": true, "private": true,
}

func keyWords(k string) []string {
	var out []string
	r := []rune(k)
	start := -1
	flush := func(i int) {
		if start >= 0 {
			out = append(out, strings.ToLower(string(r[start:i])))
		}
		start = -1
	}
	kind := func(c rune) int { // 0 other, 1 lower, 2 upper, 3 digit
		switch {
		case unicode.IsLower(c):
			return 1
		case unicode.IsUpper(c):
			return 2
		case unicode.IsDigit(c):
			return 3
		}
		return 0
	}
	for i, c := range r {
		k := kind(c)
		if k == 0 {
			flush(i)
			continue
		}
		if start >= 0 {
			p := kind(r[i-1])
			next := 0
			if i+1 < len(r) {
				next = kind(r[i+1])
			}
			if (p == 1 && k == 2) || (p == 3) != (k == 3) || (p == 2 && k == 2 && next == 1) {
				flush(i) // aB, a1/1a, ABc
			}
		}
		if start < 0 {
			start = i
		}
	}
	flush(len(r))
	return out
}

// secretKey: the key of a SavedVariables table names a secret (see fbSecretWords).
func secretKey(k string) bool {
	for _, w := range keyWords(k) {
		if fbSecretWords[w] || strings.HasPrefix(w, "passw") {
			return true
		}
	}
	return false
}

// Group codes in text. ParseGroupCode accepts "GS" or not, separators or not, any case, and
// O for 0, I and L for 1; so a code character is any letter except U, or a digit.
const fbCodeChar = `[0-9A-TV-Za-tv-z]`

var fbCodeRes = []*regexp.Regexp{
	regexp.MustCompile(`(?i)\bGS[-_ ]?(?:` + fbCodeChar + `{4}[-_ ]?){7}` + fbCodeChar + `{4}\b`), // GS-XXXX-…
	regexp.MustCompile(`\b(?:` + fbCodeChar + `{4}[-_ ]){7}` + fbCodeChar + `{4}\b`),              // XXXX-XXXX-… (8 groups)
	regexp.MustCompile(`\b[0-9A-TV-Z]{32}\b`),                                                     // 32 in a row, upper case as shown
}

const fbRedacted = "[entfernt]"
const fbCodeRedacted = "[Gruppencode entfernt]"

// redactor removes group codes from text: everything shaped like a code (fbCodeRes) and the
// own code in any spelling ParseGroupCode accepts (any case, separators, O/I/L, with or
// without "GS"), lower-case and unseparated included.
type redactor struct{ res []*regexp.Regexp }

func newRedactor(code string) *redactor {
	r := &redactor{res: fbCodeRes}
	if raw, err := ParseGroupCode(code); err == nil {
		canon := formatCode(raw) // "GS-" + 8 groups of the canonical characters
		var b strings.Builder
		b.WriteString(`(?:GS[-_ ]?)?`)
		for i, c := range strings.ReplaceAll(strings.TrimPrefix(canon, "GS-"), "-", "") {
			if i > 0 {
				b.WriteString(`[-_ ]?`)
			}
			switch c {
			case '0':
				b.WriteString(`[0O]`)
			case '1':
				b.WriteString(`[1IL]`)
			default:
				b.WriteString(regexp.QuoteMeta(string(c)))
			}
		}
		r.res = append(append([]*regexp.Regexp{}, fbCodeRes...), regexp.MustCompile(`(?i)`+b.String()))
	}
	return r
}

// Text redacts one string; returns it and the number of codes removed.
func (r *redactor) Text(s string) (string, int) {
	out, n := r.Parts([]string{s})
	return out[0], n
}

// Parts redacts a sequence of pieces as if they were one text (a code split across two debug
// log entries is found too); every piece keeps its place, cut parts become fbCodeRedacted.
func (r *redactor) Parts(parts []string) ([]string, int) {
	joined := strings.Join(parts, "")
	mask := make([]bool, len(joined))
	any := false
	for _, re := range r.res {
		for _, m := range re.FindAllStringIndex(joined, -1) {
			for i := m[0]; i < m[1]; i++ {
				mask[i] = true
			}
			any = true
		}
	}
	if !any {
		return parts, 0
	}
	n := 0
	for i := range mask {
		if mask[i] && (i == 0 || !mask[i-1]) {
			n++
		}
	}
	out := make([]string, len(parts))
	off := 0
	for p, s := range parts {
		var b strings.Builder
		for i := 0; i < len(s); i++ {
			if !mask[off+i] {
				b.WriteByte(s[i])
			} else if i == 0 || !mask[off+i-1] {
				b.WriteString(fbCodeRedacted)
			}
		}
		out[p] = b.String()
		off += len(s)
	}
	return out, n
}

// RedactCodes is newRedactor(code).Text(s).
func RedactCodes(s, code string) (string, int) { return newRedactor(code).Text(s) }

type luaWriter struct {
	b       strings.Builder
	redact  *redactor
	removed int
}

// renderVar writes "name = <value>" with secrets removed (see SanitizeSavedVariables).
func renderVar(name string, v any, redact *redactor) (string, int) {
	w := &luaWriter{redact: redact}
	w.b.WriteString(name + " = ")
	w.value(v, 0)
	w.b.WriteString("\n")
	return w.b.String(), w.removed
}

func luaKey(k string) string {
	if _, err := strconv.ParseFloat(k, 64); err == nil {
		return "[" + k + "]"
	}
	ident := k != ""
	for i := 0; i < len(k); i++ {
		if !isIdent(k[i], i == 0) {
			ident = false
		}
	}
	if ident {
		return k
	}
	return "[" + LuaQuote(k) + "]"
}

func (w *luaWriter) value(v any, depth int) {
	switch x := v.(type) {
	case *Table:
		w.table(x, depth)
	case string:
		s, n := w.redact.Text(x)
		w.removed += n
		w.b.WriteString(LuaQuote(s))
	case float64:
		w.b.WriteString(strconv.FormatFloat(x, 'g', -1, 64))
	case bool:
		w.b.WriteString(strconv.FormatBool(x))
	case nil:
		w.b.WriteString("nil")
	default:
		w.b.WriteString(LuaQuote(fmt.Sprint(x)))
	}
}

func (w *luaWriter) table(t *Table, depth int) {
	if t == nil || (len(t.Array) == 0 && len(t.Hash) == 0) {
		w.b.WriteString("{}")
		return
	}
	pad := strings.Repeat("  ", depth+1)
	w.b.WriteString("{\n")
	for _, v := range t.Array {
		w.b.WriteString(pad)
		w.value(v, depth+1)
		w.b.WriteString(",\n")
	}
	keys := make([]string, 0, len(t.Hash))
	for k := range t.Hash {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool {
		a, ea := strconv.ParseFloat(keys[i], 64)
		b, eb := strconv.ParseFloat(keys[j], 64)
		if ea == nil && eb == nil {
			return a < b
		}
		if (ea == nil) != (eb == nil) {
			return ea == nil
		}
		return keys[i] < keys[j]
	})
	for _, k := range keys {
		shown, n := w.redact.Text(k) // a code can also be a key
		w.removed += n
		w.b.WriteString(pad + luaKey(shown) + " = ")
		if secretKey(k) {
			w.removed++
			w.b.WriteString(LuaQuote(fbRedacted))
		} else {
			w.value(t.Hash[k], depth+1)
		}
		w.b.WriteString(",\n")
	}
	w.b.WriteString(strings.Repeat("  ", depth) + "}")
}

// SanitizeSavedVariables re-writes a SavedVariables file without secrets: values of keys that
// look like codes, tokens or keys become "[entfernt]", group codes in strings too. Only the
// variable `keep` is written. Unreadable files are never sent raw.
func SanitizeSavedVariables(src, keep, code string) (string, int, error) {
	vars, err := ParseSavedVariables(src)
	if err != nil {
		return "", 0, err
	}
	v, ok := vars[keep]
	if !ok {
		return "", 0, fmt.Errorf("%s fehlt", keep)
	}
	text, n := renderVar(keep, v, newRedactor(code))
	return text, n, nil
}

var debugStamp = regexp.MustCompile(`^-?\d+(\.\d+)? `)

// TankListDebugLog turns the /tl debug ring buffer (TankListDB.debugLog) into readable text,
// oldest entry first. Returns "" when there is no log.
func TankListDebugLog(db *Table, redact *redactor) (string, int) {
	log := db.Sub("debugLog")
	if log == nil {
		return "", 0
	}
	entries := log.Sub("entries")
	byIndex := map[int]string{}
	if entries != nil {
		for i, v := range entries.Array {
			if s, ok := v.(string); ok {
				byIndex[i+1] = s
			}
		}
		for k, v := range entries.Hash {
			if i, err := strconv.Atoi(k); err == nil {
				if s, ok := v.(string); ok {
					byIndex[i] = s
				}
			}
		}
	}
	idx := make([]int, 0, len(byIndex))
	for i := range byIndex {
		idx = append(idx, i)
	}
	next := int(log.Num("next"))
	sort.Slice(idx, func(a, b int) bool {
		x, y := idx[a], idx[b]
		if (x >= next) != (y >= next) {
			return x >= next // the slot "next" and after are older (ring buffer)
		}
		return x < y
	})
	var b strings.Builder
	fmt.Fprintf(&b, "TankList /tl debug: %d Einträge, älteste zuerst (Spielzeit in Sekunden, Ereignis)\n\n", len(idx))
	// Entries look like "123.456 message". The messages are redacted as one text, so a code
	// that a long line split over two entries is found as well.
	stamps, msgs := make([]string, len(idx)), make([]string, len(idx))
	for j, i := range idx {
		e := byIndex[i]
		if m := debugStamp.FindStringIndex(e); m != nil {
			stamps[j], msgs[j] = e[:m[1]], e[m[1]:]
		} else {
			msgs[j] = e
		}
	}
	msgs, removed := redact.Parts(msgs)
	for j := range msgs {
		b.WriteString(stamps[j] + msgs[j] + "\n")
	}
	return b.String(), removed
}

func fbItem(id, title, name, text string) FeedbackItem {
	if len(text) > fbMaxAttachment {
		text = text[:fbMaxAttachment] + "\n… (gekürzt / cut)\n"
	}
	return FeedbackItem{ID: id, Title: title, Name: name, Text: text, Size: len(text)}
}

// FeedbackVersionInfo is the launcher's own state for versions.txt: support sees at once
// whether a computer lags behind the catalog and how its last update check went.
type FeedbackVersionInfo struct {
	Catalog    *Catalog  // newest catalog the launcher knows (nil: none loaded)
	CatalogErr string    // last error while loading it
	Checked    time.Time // last update check (zero: none yet in this run)
	Result     string    // its result: "aktualisiert: …", "nichts zu tun" or "Fehler: …"
	Now        time.Time // for the age of the check (zero: time.Now)
}

// feedbackVersions writes versions.txt: per addon "installiert X, neueste laut Katalog Y",
// the launcher itself against the catalog, and the last update check with its result.
// Error texts lose the WoW path, the home folder and group codes.
func feedbackVersions(wow, code string, info FeedbackVersionInfo) string {
	scrub := func(s string) string {
		if wow != "" {
			s = strings.ReplaceAll(s, wow, "<WoW-Ordner>")
		}
		if home, err := os.UserHomeDir(); err == nil && len(home) > 3 {
			s = strings.ReplaceAll(s, home, "~")
		}
		s, _ = newRedactor(code).Text(s)
		return s
	}
	now := info.Now
	if now.IsZero() {
		now = time.Now()
	}
	c := info.Catalog
	var v strings.Builder
	fmt.Fprintf(&v, "Questbond Launcher %s\n", Version)
	switch {
	case c != nil:
		fmt.Fprintf(&v, "Neuester Release (Katalog): %s\n", c.Release)
		if c.LauncherVersion != "" {
			behind := ""
			if NewerVersion(c.LauncherVersion, Version) {
				behind = " – VERALTET"
			}
			fmt.Fprintf(&v, "Launcher: installiert %s, neueste laut Katalog %s%s\n", Version, c.LauncherVersion, behind)
		}
		if info.CatalogErr != "" {
			fmt.Fprintf(&v, "Katalog zuletzt nicht erreichbar: %s\n", scrub(info.CatalogErr))
		}
	case info.CatalogErr != "":
		fmt.Fprintf(&v, "Katalog nicht geladen: %s\n", scrub(info.CatalogErr))
	default:
		v.WriteString("Katalog noch nicht geladen\n")
	}
	if info.Checked.IsZero() {
		v.WriteString("Letzte Update-Prüfung: noch keine seit dem Start\n")
	} else {
		age := now.Sub(info.Checked).Round(time.Minute)
		fmt.Fprintf(&v, "Letzte Update-Prüfung: %s (vor %d Min.)\nErgebnis: %s\n",
			info.Checked.Format("2006-01-02 15:04:05 -07:00"), int(age.Minutes()), scrub(info.Result))
	}
	if !IsWoWDir(wow) {
		v.WriteString("Kein WoW-Ordner gewählt\n")
		return v.String()
	}
	v.WriteString("Addons im WoW-Ordner (installiert / neueste laut Katalog):\n")
	for _, name := range fbVersionFolders {
		_, exists, dev, ver := localState(wow, name)
		inst := "nicht installiert"
		switch {
		case exists && dev:
			inst = "installiert " + ver + " (Entwicklerordner)"
		case exists && ver == "":
			inst = "installiert, Version unbekannt"
		case exists:
			inst = "installiert " + ver
		}
		var a *CatalogAddon
		if c != nil {
			a = c.Find(name)
		}
		switch {
		case c == nil:
			fmt.Fprintf(&v, "  %s: %s, neueste laut Katalog unbekannt\n", name, inst)
		case a == nil:
			fmt.Fprintf(&v, "  %s: %s (nicht im Katalog)\n", name, inst)
		default:
			behind := ""
			if exists && !dev && (ver == "" || NewerVersion(a.Version, ver)) {
				behind = " – VERALTET"
			}
			fmt.Fprintf(&v, "  %s: %s, neueste laut Katalog %s%s\n", name, inst, a.Version, behind)
		}
	}
	fmt.Fprintf(&v, "Interface (Questbond.toc): %s\n", interfaceVersion(addonsDir(wow)))
	return v.String()
}

// CollectFeedback reads everything the window offers to attach. It only reads the launcher's
// own state, the TOC versions of our addon folders and the SavedVariables of our addons.
// WoW account folder names and paths are not sent (accounts are "Konto 1", "Konto 2", …).
func CollectFeedback(wow, code string, info FeedbackVersionInfo) []FeedbackItem {
	items := []FeedbackItem{
		fbItem("versions", "Launcher- und Addon-Versionen", "versions.txt", feedbackVersions(wow, code, info)),
		fbItem("os", "Betriebssystem", "system.txt", fmt.Sprintf("%s\n%s/%s\n", osVersion(), runtime.GOOS, runtime.GOARCH)),
	}
	if !IsWoWDir(wow) {
		return items
	}
	redact := newRedactor(code)
	accs := Accounts(wow)
	sort.Slice(accs, func(i, j int) bool { return accs[i].Name < accs[j].Name })
	for n, acc := range accs {
		dir := filepath.Dir(acc.SVPath)
		konto := fmt.Sprintf("Konto %d", n+1)
		for _, a := range fbAddons {
			src, err := os.ReadFile(filepath.Join(dir, a.Name+".lua"))
			if err != nil {
				continue
			}
			id := fmt.Sprintf("sv:%d:%s", n+1, a.Name)
			name := fmt.Sprintf("konto%d-%s.lua", n+1, a.Name)
			title := fmt.Sprintf("%s: SavedVariables %s", konto, a.Name)
			vars, perr := ParseSavedVariables(string(src))
			if perr != nil {
				// Not even the parser's message: it may quote a piece of the file.
				it := fbItem(id, title, name, "-- Datei nicht lesbar, Inhalt wird nicht mitgeschickt.\n")
				it.Note = "nicht lesbar"
				items = append(items, it)
				continue
			}
			db, _ := vars[a.Var].(*Table)
			if a.Name == "TankList" && db != nil {
				if text, r := TankListDebugLog(db, redact); text != "" {
					it := fbItem(fmt.Sprintf("debug:%d", n+1), konto+": TankList /tl debug-Mitschnitt",
						fmt.Sprintf("konto%d-tanklist-debug.txt", n+1), text)
					if r > 0 {
						it.Note = fmt.Sprintf("%d entfernt", r)
					}
					items = append(items, it)
					// The log goes as its own readable file; the Lua copy only points to it.
					db.Hash["debugLog"] = fmt.Sprintf("→ konto%d-tanklist-debug.txt", n+1)
				}
			}
			text, removed := renderVar(a.Var, vars[a.Var], redact)
			it := fbItem(id, title, name, text)
			if removed > 0 {
				it.Note = fmt.Sprintf("%d Felder entfernt", removed)
			}
			items = append(items, it)
		}
	}
	return items
}

// ----------------------------------------------------------------------------------------
// The report as it goes out
// ----------------------------------------------------------------------------------------

type fbAttachment struct {
	Name string `json:"name"`
	Text string `json:"text"`
}

type fbShot struct {
	Name string `json:"name"`
	Type string `json:"type"`
	Data string `json:"data"` // base64
}

// FeedbackFields are the three short fields of the form (0.8.16). The keys stay the same for
// every kind; for a wish the window asks "Was willst du tun?", "Was soll passieren?", "Wozu?".
type FeedbackFields struct {
	Gemacht  string `json:"gemacht"`
	Erwartet string `json:"erwartet"`
	Passiert string `json:"passiert"`
}

// FeedbackAnswer links a report to a follow-up question about an earlier report.
type FeedbackAnswer struct {
	Auf   string `json:"auf"`   // FB-XXXX-XXXX-XXXX-XXXX
	Frage string `json:"frage"` // an id of fbQuestionIDs
}

// fbPayload v2: the three fields instead of one free text (v1, launcher up to 0.8.15).
type fbPayload struct {
	V           int             `json:"v"`
	Kind        string          `json:"kind"`
	Addon       string          `json:"addon"`
	Felder      FeedbackFields  `json:"felder"`
	Antwort     *FeedbackAnswer `json:"antwort,omitempty"`
	Launcher    string          `json:"launcher"`
	OS          string         `json:"os"`
	Attachments []fbAttachment `json:"attachments"`
	Shot        *fbShot        `json:"shot,omitempty"`
	// Rid: random id of this prepared report. A retry (e.g. after a timeout) sends the same
	// body with a new nonce; the worker answers with the same number and stores it once.
	Rid string `json:"rid"`
}

// FeedbackForm is what the window sends to /api/feedback/prepare.
type FeedbackForm struct {
	Preview string          `json:"preview"`
	Kind    string          `json:"kind"`
	Addon   string          `json:"addon"`
	Fields  FeedbackFields  `json:"fields"`
	Answer  *FeedbackAnswer `json:"answer"`
	Include []string        `json:"include"`
	Shot    *fbShot         `json:"shot"`
}

// FeedbackReady is the prepared report as the window shows it before "Senden".
type FeedbackReady struct {
	ID          string           `json:"id"`
	Kind        string           `json:"kind"`
	Addon       string           `json:"addon"`
	Fields      FeedbackFields   `json:"fields"`
	Answer      *FeedbackAnswer  `json:"answer,omitempty"`
	TextRemoved int              `json:"textRemoved"`
	Launcher    string           `json:"launcher"`
	OS          string           `json:"os"`
	Attachments []map[string]any `json:"attachments"`
	Shot        map[string]any   `json:"shot,omitempty"`
	Bytes       int              `json:"bytes"`
	body        []byte
}

var shotName = regexp.MustCompile(`[^A-Za-z0-9._-]+`)

// BuildFeedback turns the form plus the previewed attachments into the exact request body.
func BuildFeedback(f FeedbackForm, items []FeedbackItem, code string) (*FeedbackReady, error) {
	switch f.Kind {
	case "bug", "wish", "other":
	default:
		return nil, errors.New("Art fehlt / kind missing")
	}
	removed := 0
	field := func(s string) (string, error) {
		out, n := RedactCodes(strings.TrimSpace(s), code)
		removed += n
		if len([]rune(out)) > fbMaxField {
			return "", fmt.Errorf("ein Feld ist zu lang (höchstens %d Zeichen) / a field is too long", fbMaxField)
		}
		return out, nil
	}
	var fields FeedbackFields
	var err error
	if fields.Gemacht, err = field(f.Fields.Gemacht); err != nil {
		return nil, err
	}
	if fields.Erwartet, err = field(f.Fields.Erwartet); err != nil {
		return nil, err
	}
	if fields.Passiert, err = field(f.Fields.Passiert); err != nil {
		return nil, err
	}
	var answer *FeedbackAnswer
	if f.Answer != nil {
		if !fbIDPattern.MatchString(f.Answer.Auf) || !isQuestionID(f.Answer.Frage) {
			return nil, errors.New("Rückfrage unbekannt / unknown question")
		}
		answer = &FeedbackAnswer{Auf: f.Answer.Auf, Frage: f.Answer.Frage}
	}
	addon, n := RedactCodes(f.Addon, code)
	removed += n
	if a := []rune(addon); len(a) > 40 {
		addon = string(a[:40])
	}
	p := fbPayload{V: 2, Kind: f.Kind, Addon: addon, Felder: fields, Antwort: answer, Launcher: Version, OS: osVersion() + " " + runtime.GOOS + "/" + runtime.GOARCH,
		Attachments: []fbAttachment{}, Rid: randomHex(16)}
	if len(p.OS) > 120 {
		p.OS = p.OS[:120]
	}
	total := 0
	r := &FeedbackReady{Kind: p.Kind, Addon: p.Addon, Fields: fields, Answer: answer, TextRemoved: removed, Launcher: p.Launcher, OS: p.OS, Attachments: []map[string]any{}}
	for _, it := range items {
		if !containsFold(f.Include, it.ID) {
			continue
		}
		p.Attachments = append(p.Attachments, fbAttachment{Name: it.Name, Text: it.Text})
		r.Attachments = append(r.Attachments, map[string]any{"name": it.Name, "title": it.Title, "size": it.Size})
		total += len(it.Text)
	}
	if len(p.Attachments) > fbMaxAttachments || total > fbMaxAttachmentsTotal {
		return nil, fmt.Errorf("Anhänge zu groß (höchstens %d Dateien, zusammen %d MB): bitte einige abwählen / attachments too large, untick some",
			fbMaxAttachments, fbMaxAttachmentsTotal>>20)
	}
	if f.Shot != nil && f.Shot.Data != "" {
		raw, err := base64.StdEncoding.DecodeString(f.Shot.Data)
		if err != nil {
			return nil, errors.New("Bild nicht lesbar / image not readable")
		}
		if len(raw) > fbMaxShot {
			return nil, fmt.Errorf("Bild zu groß (höchstens %d MB) / image too large", fbMaxShot>>20)
		}
		typ := http.DetectContentType(raw)
		switch typ {
		case "image/png", "image/jpeg", "image/webp", "image/gif":
		default:
			return nil, errors.New("nur PNG, JPEG, WebP oder GIF / only PNG, JPEG, WebP or GIF")
		}
		name := strings.Trim(shotName.ReplaceAllString(filepath.Base(f.Shot.Name), "_"), "._")
		if name == "" {
			name = "screenshot"
		}
		if len(name) > 60 {
			name = name[:60]
		}
		p.Shot = &fbShot{Name: name, Type: typ, Data: f.Shot.Data}
		r.Shot = map[string]any{"name": name, "type": typ, "size": len(raw)}
	}
	if fields.Gemacht == "" && fields.Erwartet == "" && fields.Passiert == "" && p.Shot == nil {
		return nil, errors.New("Bitte fülle mindestens ein Feld aus / please fill in at least one field")
	}
	body, err := json.Marshal(p)
	if err != nil {
		return nil, err
	}
	if len(body) > fbMaxBody {
		return nil, fmt.Errorf("Meldung zu groß (%d MB, höchstens %d MB): bitte Anhänge abwählen oder ein kleineres Bild nehmen / report too large",
			(len(body)+(1<<20)-1)>>20, fbMaxBody>>20)
	}
	r.body, r.Bytes, r.ID = body, len(body), randomHex(12)
	return r, nil
}
