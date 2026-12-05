package main

// Filter cases from the review of 996a4ff, one test each. All codes are throwaway codes.

import (
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
)

const throwaway = "GS-0011-2233-4455-6677-8899-AABB-CCDD-EEFF" // valid, made up, has 0 and 1

func TestSecretKeyWholeWords(t *testing.T) {
	for _, k := range []string{"hmac", "hmacKey", "sig", "signature", "salt", "nonce", "psk", "bearer", "bearerToken",
		"credential", "credentials", "private", "privateKey", "groupCode", "code", "api_key", "APIKey", "apikey",
		"sessionId", "password", "Passwort", "token", "auth", "cookie", "secret", "key"} {
		if !secretKey(k) {
			t.Errorf("%q not treated as secret", k)
		}
	}
	for _, k := range []string{"Decoder-Realm", "Decoder", "monkey", "Codex", "author", "keyboardLayout", "signal",
		"Luigi Beton", "Bert-Realm", "chips", "debugLog", "width", "tracker", "1", "Saltwater-Realm"} {
		if secretKey(k) {
			t.Errorf("%q treated as secret (would delete a whole branch)", k)
		}
	}
}

func TestSanitizeKeepsDecoderRealm(t *testing.T) {
	src := `QuestbondDB = {
["members"] = { ["Decoder-Realm"] = true, ["Bert-Realm"] = true },
["chars"] = { ["Decoder-Realm"] = { ["v"] = 3, ["q"] = "0:2.6" } },
["hmac"] = "abc", ["nonce"] = "n1", ["psk"] = "p", ["bearer"] = "b", ["credential"] = "c", ["private"] = { ["x"] = 1 },
["salt"] = "s", ["sig"] = "g",
}`
	out, n, err := SanitizeSavedVariables(src, "QuestbondDB", "")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out, `["Decoder-Realm"] = {`) || !strings.Contains(out, `q = "0:2.6"`) {
		t.Fatalf("Decoder-Realm lost:\n%s", out)
	}
	if n != 8 || strings.Contains(out, `"abc"`) || strings.Contains(out, `"n1"`) || strings.Contains(out, "x = 1") {
		t.Fatalf("removed %d:\n%s", n, out)
	}
}

func TestRedactCodeSpellings(t *testing.T) {
	r := newRedactor(throwaway)
	for _, s := range []string{
		throwaway,
		"0011223344556677889" + "9AABBCCDDEEFF",      // own code, no GS, no separators
		"gs oo1l 2233 4455 6677 8899 aabb ccdd eeff", // O for 0, L for 1, lower case, spaces
		"GSOOIL22334455667788" + "99AABBCCDDEEFF",    // O/I/L, no separators
		"ZZZZ-YYYY-XXXX-WWWW-VVVV-TTTT-SSSS-RRRR",    // a foreign code without GS
		"GS-ZZZZ-YYYY-XXXX-WWWW-VVVV-TTTT-SSSS-RRRR", // a foreign code with GS
		"ZZZZYYYYXXXXWWWWVVVVTTTTSSSS" + "RRRR",      // a foreign code in one run (upper case as shown)
		"gs-zzzz-yyyy-xxxx-wwww-vvvv-tttt-ssss-rrrr", // foreign, lower case, with GS
	} {
		out, n := r.Text("Code: " + s + " ende")
		if n != 1 || out != "Code: [Gruppencode entfernt] ende" {
			t.Errorf("%q -> %q (%d)", s, out, n)
		}
	}
	for _, s := range []string{"d41d8cd98f00b204e9800998ecf8427e", "Luigi Beton", "0:2.6:17.5", "UNIT_SPELLCAST_START nameplate3"} {
		if out, n := r.Text(s); n != 0 || out != s {
			t.Errorf("false positive %q -> %q", s, out)
		}
	}
}

func TestRedactCodeAsTableKey(t *testing.T) {
	src := `TavernHoldemDB = { ["chips"] = { ["` + throwaway + `"] = 5, ["Anna"] = 900 } }`
	out, n, err := SanitizeSavedVariables(src, "TavernHoldemDB", throwaway)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(out, "AABB") || !strings.Contains(out, `["[Gruppencode entfernt]"] = 5`) || n != 1 || !strings.Contains(out, "Anna = 900") {
		t.Fatalf("%d:\n%s", n, out)
	}
}

func TestDebugLogCodeAcrossEntries(t *testing.T) {
	src := `TankListDB = { ["debugLog"] = { ["entries"] = {
"100.000 paste GS-ZZZZ-YYYY-XX",
"100.500 XX-WWWW-VVVV-TTTT-SSSS-RRRR rest",
"101.000 UNIT_SPELLCAST_START nameplate3",
}, ["next"] = 4, ["size"] = 400 } }`
	vars, err := ParseSavedVariables(src)
	if err != nil {
		t.Fatal(err)
	}
	text, n := TankListDebugLog(vars["TankListDB"].(*Table), newRedactor(""))
	for _, bad := range []string{"ZZZZ", "YYYY", "WWWW", "RRRR"} {
		if strings.Contains(text, bad) {
			t.Fatalf("code piece %q left:\n%s", bad, text)
		}
	}
	for _, keep := range []string{"100.000 paste [Gruppencode entfernt]\n", "100.500 [Gruppencode entfernt] rest\n", "101.000 UNIT_SPELLCAST_START nameplate3\n"} {
		if !strings.Contains(text, keep) {
			t.Fatalf("missing %q:\n%s", keep, text)
		}
	}
	if n != 1 {
		t.Fatalf("count %d", n)
	}
}

func TestAddonFieldFiltered(t *testing.T) {
	r, err := BuildFeedback(FeedbackForm{Kind: "bug", Addon: "TankList " + throwaway, Fields: FeedbackFields{Passiert: "x"}}, nil, throwaway)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(r.body), "AABB") || strings.Contains(r.Addon, "AABB") {
		t.Fatalf("code in addon: %s", r.body)
	}
}

func TestTooLargeIsSaidClearly(t *testing.T) {
	var big []FeedbackItem // four attachments of 1 MB each (fbItem cuts each at 1 MB)
	for _, id := range []string{"a", "b", "c", "d"} {
		big = append(big, fbItem(id, id, id+".txt", strings.Repeat("x", 1<<20)))
	}
	_, err := BuildFeedback(FeedbackForm{Kind: "bug", Fields: FeedbackFields{Passiert: "x"}, Include: []string{"a", "b", "c", "d"}}, big, "")
	if err == nil || !strings.Contains(err.Error(), "zu groß") {
		t.Fatalf("attachments over 3 MB: %v", err)
	}
	// Control characters grow sixfold in JSON (\u0001): the body check catches it before sending.
	var ctrl []FeedbackItem // 3 x 1000 KB, under the 3 MB of text, but 18 MB as JSON
	for _, id := range []string{"c", "d", "e"} {
		ctrl = append(ctrl, fbItem(id, id, id+".txt", strings.Repeat("\x01", 1000<<10)))
	}
	_, err = BuildFeedback(FeedbackForm{Kind: "bug", Fields: FeedbackFields{Passiert: "x"}, Include: []string{"c", "d", "e"}}, ctrl, "")
	if err == nil || !strings.Contains(err.Error(), "Meldung zu groß") {
		t.Fatalf("body over %d MB: %v", fbMaxBody>>20, err)
	}
}

// After a lost answer (timeout, 502) "Senden" again sends the same report (same rid, new
// nonce); the worker stores it once and both attempts mean one report.
func TestFeedbackRetryAfterLostAnswerIsIdempotent(t *testing.T) {
	code := NewGroupCode()
	key, _ := NewFeedbackKey(code)
	worker := &fakeFeedbackWorker{allowed: key, loseAnswers: 1}
	ws := httptest.NewServer(worker)
	defer ws.Close()
	h := &fakeHost{cfg: Config{WoW: t.TempDir(), Code: code, FeedbackServer: ws.URL}}
	l := NewLauncher(h, "http://127.0.0.1:1/latest", "", func(string) {})
	l.CheckFeedbackSoon()
	waitFeedbackCheck(t, l)
	pid, _ := l.FeedbackPreview()
	r, err := l.FeedbackPrepare(FeedbackForm{Preview: pid, Kind: "bug", Fields: FeedbackFields{Passiert: "Absturz"}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := l.FeedbackSend(r.ID); err == nil {
		t.Fatal("lost answer not reported")
	}
	id, err := l.FeedbackSend(r.ID)
	if err != nil || id != "FB-7K3Q-9XAB-CD12-EF34" {
		t.Fatalf("retry: %q %v", id, err)
	}
	worker.mu.Lock()
	defer worker.mu.Unlock()
	if worker.attempts != 2 || len(worker.reports) != 1 {
		t.Fatalf("attempts %d, stored %d", worker.attempts, len(worker.reports))
	}
	var p fbPayload
	json.Unmarshal(worker.reports[0], &p)
	if len(p.Rid) != 32 {
		t.Fatalf("rid %q", p.Rid)
	}
}
