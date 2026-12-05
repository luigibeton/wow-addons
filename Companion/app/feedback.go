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
)

// DefaultFeedbackServer is the deployed feedback worker (Companion/feedback).
var DefaultFeedbackServer = "https://questbond-feedback.baeblade.workers.dev"

// Limits on the launcher side (the worker checks the same and rejects more).
const (
	fbMaxText       = 8000
	fbMaxAttachment = 1024 * 1024 // characters of one text attachment (cut with a note)
	fbMaxShot       = 5 * 1024 * 1024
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

// SendFeedback posts a prepared report and returns its number (FB-XXXXXX).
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
		return "", errors.New("Feedback ist für diese Gruppe nicht freigeschaltet / not enabled for this group")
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

// Redaction: keys that look like secrets and anything that looks like a group code.
var (
	fbSecretKey = regexp.MustCompile(`(?i)(code|token|secret|passw|auth|session|cookie|apikey|api_key|key$)`)
	fbCodeText  = regexp.MustCompile(`(?i)\bGS[-_ ]?(?:[0-9A-Z]{4}[-_ ]?){7}[0-9A-Z]{4}\b`)
)

const fbRedacted = "[entfernt]"

// redactor replaces group codes in text: anything shaped like a code and the own code in any
// spelling (with or without dashes, spaces, any case). Returns the text and the count.
type redactor func(string) (string, int)

func newRedactor(code string) redactor {
	var own *regexp.Regexp
	if _, err := ParseGroupCode(code); err == nil {
		plain := strings.NewReplacer("-", "", " ", "", "_", "").Replace(strings.ToUpper(strings.TrimSpace(code)))
		plain = strings.TrimPrefix(plain, "GS")
		own = regexp.MustCompile(`(?i)` + strings.Join(strings.Split(plain, ""), `[-_ ]?`))
	}
	return func(s string) (string, int) {
		n := 0
		cut := func(string) string { n++; return "[Gruppencode entfernt]" }
		s = fbCodeText.ReplaceAllStringFunc(s, cut)
		if own != nil {
			s = own.ReplaceAllStringFunc(s, cut)
		}
		return s, n
	}
}

// RedactCodes is newRedactor(code)(s).
func RedactCodes(s, code string) (string, int) { return newRedactor(code)(s) }

type luaWriter struct {
	b       strings.Builder
	redact  redactor
	removed int
}

// renderVar writes "name = <value>" with secrets removed (see SanitizeSavedVariables).
func renderVar(name string, v any, redact redactor) (string, int) {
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
		s, n := w.redact(x)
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
		w.b.WriteString(pad + luaKey(k) + " = ")
		if fbSecretKey.MatchString(k) {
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

// TankListDebugLog turns the /tl debug ring buffer (TankListDB.debugLog) into readable text,
// oldest entry first. Returns "" when there is no log.
func TankListDebugLog(db *Table, redact redactor) (string, int) {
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
	removed := 0
	for _, i := range idx {
		s, n := redact(byIndex[i])
		removed += n
		b.WriteString(s + "\n")
	}
	return b.String(), removed
}

func fbItem(id, title, name, text string) FeedbackItem {
	if len(text) > fbMaxAttachment {
		text = text[:fbMaxAttachment] + "\n… (gekürzt / cut)\n"
	}
	return FeedbackItem{ID: id, Title: title, Name: name, Text: text, Size: len(text)}
}

// CollectFeedback reads everything the window offers to attach. It only reads the launcher's
// own state, the TOC versions of our addon folders and the SavedVariables of our addons.
// WoW account folder names and paths are not sent (accounts are "Konto 1", "Konto 2", …).
func CollectFeedback(wow, code, release string) []FeedbackItem {
	var v strings.Builder
	fmt.Fprintf(&v, "Questbond Launcher %s\n", Version)
	if release != "" {
		fmt.Fprintf(&v, "Neuester Release (Katalog): %s\n", release)
	}
	if IsWoWDir(wow) {
		v.WriteString("Addons im WoW-Ordner:\n")
		for _, name := range fbVersionFolders {
			_, exists, dev, ver := localState(wow, name)
			switch {
			case !exists:
				fmt.Fprintf(&v, "  %s: nicht installiert\n", name)
			case dev:
				fmt.Fprintf(&v, "  %s: %s (Entwicklerordner)\n", name, ver)
			default:
				fmt.Fprintf(&v, "  %s: %s\n", name, ver)
			}
		}
		fmt.Fprintf(&v, "Interface (Questbond.toc): %s\n", interfaceVersion(addonsDir(wow)))
	} else {
		v.WriteString("Kein WoW-Ordner gewählt\n")
	}
	items := []FeedbackItem{
		fbItem("versions", "Launcher- und Addon-Versionen", "versions.txt", v.String()),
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

type fbPayload struct {
	V           int            `json:"v"`
	Kind        string         `json:"kind"`
	Addon       string         `json:"addon"`
	Text        string         `json:"text"`
	Launcher    string         `json:"launcher"`
	OS          string         `json:"os"`
	Attachments []fbAttachment `json:"attachments"`
	Shot        *fbShot        `json:"shot,omitempty"`
}

// FeedbackForm is what the window sends to /api/feedback/prepare.
type FeedbackForm struct {
	Preview string   `json:"preview"`
	Kind    string   `json:"kind"`
	Addon   string   `json:"addon"`
	Text    string   `json:"text"`
	Include []string `json:"include"`
	Shot    *fbShot  `json:"shot"`
}

// FeedbackReady is the prepared report as the window shows it before "Senden".
type FeedbackReady struct {
	ID          string           `json:"id"`
	Kind        string           `json:"kind"`
	Addon       string           `json:"addon"`
	Text        string           `json:"text"`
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
	text, removed := RedactCodes(strings.TrimSpace(f.Text), code)
	if len([]rune(text)) > fbMaxText {
		return nil, fmt.Errorf("Text zu lang (höchstens %d Zeichen) / text too long", fbMaxText)
	}
	addon := f.Addon
	if len(addon) > 40 {
		addon = addon[:40]
	}
	p := fbPayload{V: 1, Kind: f.Kind, Addon: addon, Text: text, Launcher: Version, OS: osVersion() + " " + runtime.GOOS + "/" + runtime.GOARCH,
		Attachments: []fbAttachment{}}
	if len(p.OS) > 120 {
		p.OS = p.OS[:120]
	}
	r := &FeedbackReady{Kind: p.Kind, Addon: p.Addon, Text: text, TextRemoved: removed, Launcher: p.Launcher, OS: p.OS, Attachments: []map[string]any{}}
	for _, it := range items {
		if !containsFold(f.Include, it.ID) {
			continue
		}
		p.Attachments = append(p.Attachments, fbAttachment{Name: it.Name, Text: it.Text})
		r.Attachments = append(r.Attachments, map[string]any{"name": it.Name, "title": it.Title, "size": it.Size})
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
	if p.Text == "" && p.Shot == nil {
		return nil, errors.New("Bitte beschreibe kurz, was passiert ist / please describe what happened")
	}
	body, err := json.Marshal(p)
	if err != nil {
		return nil, err
	}
	r.body, r.Bytes, r.ID = body, len(body), randomHex(12)
	return r, nil
}
