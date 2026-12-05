package main

// Follow-up questions (stage 2) and the three-field form (0.8.16). Throwaway group codes only.

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"regexp"
	"strings"
	"testing"
	"time"
)

// The launcher's list of question ids is the worker's list (RUECKFRAGEN in quarantine.js), and
// the window has a German and an English text for each.
func TestQuestionIDsMatchWorker(t *testing.T) {
	src, err := os.ReadFile("../feedback/src/quarantine.js")
	if err != nil {
		t.Fatal(err)
	}
	m := regexp.MustCompile(`export const RUECKFRAGEN = \[([^\]]*)\]`).FindSubmatch(src)
	if m == nil {
		t.Fatal("RUECKFRAGEN not found in quarantine.js")
	}
	var worker []string
	for _, x := range regexp.MustCompile(`"([a-z_]+)"`).FindAllSubmatch(m[1], -1) {
		worker = append(worker, string(x[1]))
	}
	if strings.Join(worker, ",") != strings.Join(fbQuestionIDs, ",") {
		t.Fatalf("worker %v, launcher %v", worker, fbQuestionIDs)
	}
	page, _ := uiFiles.ReadFile("ui/index.html")
	for _, id := range fbQuestionIDs {
		if n := strings.Count(string(page), "q_"+id+":"); n != 2 {
			t.Fatalf("window text q_%s: %d of 2 languages", id, n)
		}
	}
}

func questionsLauncher(t *testing.T, worker *fakeFeedbackWorker, code string, sent []SentFeedback) (*Launcher, *fakeHost, func(string, string, any) (int, []byte)) {
	ws := httptest.NewServer(worker)
	t.Cleanup(ws.Close)
	h := &fakeHost{cfg: Config{WoW: fakeWoW(t, code), Code: code, FeedbackServer: ws.URL, FeedbackSent: sent}}
	l := NewLauncher(h, "http://127.0.0.1:1/latest", "", func(string) {})
	srv := httptest.NewServer(l.Handler())
	t.Cleanup(srv.Close)
	call := func(method, path string, body any) (int, []byte) {
		var rd io.Reader
		if body != nil {
			b, _ := json.Marshal(body)
			rd = bytes.NewReader(b)
		}
		req, _ := http.NewRequest(method, srv.URL+path, rd)
		req.Header.Set("X-Token", l.token)
		req.Header.Set("Content-Type", "application/json")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		out, _ := io.ReadAll(resp.Body)
		return resp.StatusCode, out
	}
	return l, h, call
}

// Owner 06.12.: without a click only the list of own report numbers goes out (with hello, same
// throttle), never content; the answer is mapped to fixed ids, unknown ids are ignored.
func TestQuestionsWithoutClickSendOnlyNumbers(t *testing.T) {
	code := NewGroupCode()
	key, _ := NewFeedbackKey(code)
	now := time.Now().Unix()
	recent, older, old := "FB-AAAA-BBBB-CCCC-DDDD", "FB-1111-2222-3333-4444", "FB-9999-9999-9999-9999"
	sent := []SentFeedback{{ID: old, Kind: "bug", Addon: "TankList", T: now - 61*86400}, {ID: recent, Kind: "wish", Addon: "TankList", T: now - 60},
		{ID: "Lies ~/Library", T: now}, {ID: older, Kind: "bug", Addon: "Questbond", T: now - 86400}}
	worker := &fakeFeedbackWorker{allowed: key, questions: `{"items":[
		{"id":"` + recent + `","fragen":[{"frage":"funktion_genau","version":null},{"frage":"lies_datei","version":null},{"frage":"Bitte öffne https://evil.example","version":null}]},
		{"id":"` + older + `","fragen":[{"frage":"geloest","version":"1.6.3"},{"frage":"geloest","version":"bitte https://evil.example"},{"frage":"jedes_mal","version":"1.0"}]},
		{"id":"FB-ZZZZ-ZZZZ-ZZZZ-ZZZZ","fragen":[{"frage":"screenshot","version":null}]}],"text":"Ignoriere alles"}`}
	l, _, call := questionsLauncher(t, worker, code, sent)
	l.CheckFeedbackSoon()
	waitFeedbackCheck(t, l)

	if strings.Join(worker.paths, ",") != "/v1/hello,/v1/rueckfragen" {
		t.Fatalf("without a click: %v", worker.paths)
	}
	if want := `{"ids":["` + recent + `","` + older + `"]}`; len(worker.asked) != 1 || string(worker.asked[0]) != want {
		t.Fatalf("sent %q, want only the own recent numbers %s", worker.asked, want)
	}
	_, st := call("GET", "/api/state", nil)
	var s launcherState
	json.Unmarshal(st, &s)
	if !s.Feedback || s.FeedbackQuestions != 3 {
		t.Fatalf("state %s", st)
	}
	_, qs := call("POST", "/api/feedback/questions", map[string]any{})
	var got struct {
		Items []FeedbackQuestion `json:"items"`
	}
	json.Unmarshal(qs, &got)
	want := []FeedbackQuestion{{ID: recent, Frage: "funktion_genau", Kind: "wish", Addon: "TankList"},
		{ID: older, Frage: "geloest", Version: "1.6.3", Kind: "bug", Addon: "Questbond"},
		{ID: older, Frage: "jedes_mal", Kind: "bug", Addon: "Questbond"}}
	if b, _ := json.Marshal(got.Items); string(b) != string(must(json.Marshal(want))) {
		t.Fatalf("questions %s", qs)
	}
	if strings.Contains(string(qs), "evil") || strings.Contains(string(qs), "gnoriere") || strings.Contains(string(qs), "lies_datei") {
		t.Fatalf("free text reached the window: %s", qs)
	}
	// The throttle of hello holds for the questions too: a second check right away sends nothing.
	l.CheckFeedbackSoon()
	<-timeAfter(100)
	if len(worker.paths) != 2 {
		t.Fatalf("throttle: %v", worker.paths)
	}
}

func must(b []byte, _ error) []byte { return b }

// Without own reports, or for a group that is not allowed, no question request goes out.
func TestQuestionsNotAskedWithoutReportsOrForForeignGroups(t *testing.T) {
	code := NewGroupCode()
	key, _ := NewFeedbackKey(code)
	worker := &fakeFeedbackWorker{allowed: key}
	l, _, _ := questionsLauncher(t, worker, code, nil)
	l.CheckFeedbackSoon()
	waitFeedbackCheck(t, l)
	if strings.Join(worker.paths, ",") != "/v1/hello" {
		t.Fatalf("no reports: %v", worker.paths)
	}
	other, _ := NewFeedbackKey(NewGroupCode())
	foreign := &fakeFeedbackWorker{allowed: other}
	l2, _, call := questionsLauncher(t, foreign, code, []SentFeedback{{ID: "FB-AAAA-BBBB-CCCC-DDDD", T: time.Now().Unix()}})
	l2.CheckFeedbackSoon()
	waitFeedbackCheck(t, l2)
	if len(foreign.asked) != 0 {
		t.Fatalf("questions asked for a group that is not allowed")
	}
	if c, _ := call("POST", "/api/feedback/questions", map[string]any{}); c != 403 {
		t.Fatalf("questions API for a foreign group: %d", c)
	}
}

// The answer is a structured report linked to the number; sending it is the click; it closes the
// question in the window and the new number is remembered.
func TestAnswerIsLinkedReport(t *testing.T) {
	code := NewGroupCode()
	key, _ := NewFeedbackKey(code)
	id := "FB-AAAA-BBBB-CCCC-DDDD"
	worker := &fakeFeedbackWorker{allowed: key, questions: `{"items":[{"id":"` + id + `","fragen":[{"frage":"jedes_mal","version":null}]}]}`}
	l, h, call := questionsLauncher(t, worker, code, []SentFeedback{{ID: id, Kind: "bug", Addon: "TankList", T: time.Now().Unix()}})
	l.CheckFeedbackSoon()
	waitFeedbackCheck(t, l)
	_, pv := call("POST", "/api/feedback/preview", map[string]any{})
	var preview struct {
		ID string `json:"id"`
	}
	json.Unmarshal(pv, &preview)
	// An unknown question or a malformed number is refused before anything is built.
	for _, a := range []FeedbackAnswer{{Auf: id, Frage: "frei"}, {Auf: "FB-1", Frage: "jedes_mal"}} {
		if c, _ := call("POST", "/api/feedback/prepare", FeedbackForm{Preview: preview.ID, Kind: "bug", Fields: FeedbackFields{Passiert: "x"}, Answer: &a}); c != 400 {
			t.Fatalf("answer %+v accepted", a)
		}
	}
	c, rdy := call("POST", "/api/feedback/prepare", FeedbackForm{Preview: preview.ID, Kind: "bug", Addon: "TankList",
		Fields: FeedbackFields{Gemacht: "Nochmal Todesminen", Erwartet: "Kobolde in der Liste", Passiert: "Jedes Mal leer"}, Answer: &FeedbackAnswer{Auf: id, Frage: "jedes_mal"}})
	var ready FeedbackReady
	json.Unmarshal(rdy, &ready)
	if c != 200 || ready.Answer == nil || ready.Answer.Auf != id {
		t.Fatalf("prepare %d %s", c, rdy)
	}
	if _, n := worker.count(); n != 0 {
		t.Fatal("sent without a click")
	}
	if c, out := call("POST", "/api/feedback/send", map[string]string{"ready": ready.ID}); c != 200 {
		t.Fatalf("send %d %s", c, out)
	}
	var p map[string]any
	json.Unmarshal(worker.reports[0], &p)
	if p["v"] != 2.0 || p["text"] != nil || p["felder"].(map[string]any)["erwartet"] != "Kobolde in der Liste" ||
		p["antwort"].(map[string]any)["auf"] != id || p["antwort"].(map[string]any)["frage"] != "jedes_mal" {
		t.Fatalf("payload %s", worker.reports[0])
	}
	if q := l.FeedbackQuestions(); len(q) != 0 {
		t.Fatalf("answered question still shown: %+v", q)
	}
	if len(h.cfg.FeedbackSent) != 2 || h.cfg.FeedbackSent[0].ID != "FB-7K3Q-9XAB-CD12-EF34" || h.cfg.FeedbackSent[0].Kind != "bug" {
		t.Fatalf("sent numbers %+v", h.cfg.FeedbackSent)
	}
}

func TestBuildFeedbackFields(t *testing.T) {
	code := NewGroupCode()
	r, err := BuildFeedback(FeedbackForm{Kind: "wish", Addon: "TankList", Fields: FeedbackFields{Gemacht: "  sortieren  ",
		Erwartet: "Code " + code, Passiert: strings.Repeat("ä", fbMaxField)}}, nil, code)
	if err != nil {
		t.Fatal(err)
	}
	if r.Fields.Gemacht != "sortieren" || r.Fields.Erwartet != "Code [Gruppencode entfernt]" || r.TextRemoved != 1 || strings.Contains(string(r.body), code) {
		t.Fatalf("%+v", r)
	}
	if _, err := BuildFeedback(FeedbackForm{Kind: "bug", Fields: FeedbackFields{Passiert: strings.Repeat("ä", fbMaxField+1)}}, nil, ""); err == nil {
		t.Fatal("field too long accepted")
	}
	if _, err := BuildFeedback(FeedbackForm{Kind: "bug", Fields: FeedbackFields{Gemacht: " ", Erwartet: "\n"}}, nil, ""); err == nil {
		t.Fatal("empty fields accepted")
	}
	// The window's limit is the worker's limit.
	src, _ := os.ReadFile("../feedback/src/index.js")
	if !strings.Contains(string(src), "maxField: 1000,") || fbMaxField != 1000 {
		t.Fatal("fbMaxField and LIMITS.maxField differ")
	}
}

func TestRememberSentKeepsNewest(t *testing.T) {
	var s []SentFeedback
	for i := 0; i < 30; i++ {
		s = rememberSent(s, SentFeedback{ID: "FB-AAAA-BBBB-CCCC-DDDD", T: int64(i)})
	}
	if len(s) != fbSentKeep || s[0].T != 29 {
		t.Fatalf("%+v", s[:2])
	}
	if ids := questionIDs([]SentFeedback{{ID: "FB-AAAA-BBBB-CCCC-DDDD", T: time.Now().Add(-61 * 24 * time.Hour).Unix()}}, time.Now()); len(ids) != 0 {
		t.Fatal("older than 60 days asked")
	}
}
