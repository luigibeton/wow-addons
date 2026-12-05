package main

// Window API for "Feedback senden" (see feedback.go):
//   POST /api/feedback/preview  {}                       -> {id, items}   reads files, sends nothing
//   POST /api/feedback/prepare  FeedbackForm             -> FeedbackReady builds the body, sends nothing
//   POST /api/feedback/send     {ready}                  -> {id}          the only call that sends
//   POST /api/feedback/questions {}                      -> {items}       open follow-up questions
//                                                                         (fetched with hello, no network here)
// "send" is only called by the click on "Senden" in the review step of the window; it sends
// exactly the body that "prepare" returned for review, and each prepared body only once.

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"
)

type feedbackState struct {
	allowed bool
	code    string // the group code the allowed answer is for
	checked time.Time
	running bool
	preview map[string][]FeedbackItem
	order   []string // preview ids, oldest first (only the last few are kept)
	ready   map[string]*FeedbackReady
	last    string // number of the last report sent in this run
	// questions: open follow-up questions about own reports (feedback_questions.go), asked
	// together with /v1/hello; only ids, the window shows its own texts.
	questions []FeedbackQuestion
}

// CheckFeedbackSoon asks the worker in the background whether this group may send feedback:
// at most every 10 minutes, at once after the group code changed. Fails closed (no button).
func (l *Launcher) CheckFeedbackSoon() {
	cfg := l.host.Config()
	l.mu.Lock()
	due := !l.fb.running && (l.fb.code != cfg.Code || time.Since(l.fb.checked) >= 10*time.Minute)
	if due {
		l.fb.running = true
	}
	l.mu.Unlock()
	if !due {
		return
	}
	go func() {
		ok := false
		var err error
		var qs []FeedbackQuestion
		if _, perr := ParseGroupCode(cfg.Code); perr == nil {
			ok, err = FeedbackAllowed(cfg.feedbackServer(), cfg.Code, l.device())
		}
		if err != nil {
			l.log("Feedback-Server: " + err.Error())
		}
		// Follow-up questions: only for an allowed group, only the own report numbers go out.
		if ids := questionIDs(cfg.FeedbackSent, time.Now()); ok && len(ids) > 0 {
			var qerr error
			if qs, qerr = FetchQuestions(cfg.feedbackServer(), cfg.Code, l.device(), ids, cfg.FeedbackSent); qerr != nil {
				l.log("Feedback-Server: " + qerr.Error())
			}
		}
		l.set(func() {
			l.fb.allowed, l.fb.code, l.fb.checked, l.fb.running = ok, cfg.Code, time.Now(), false
			l.fb.questions = qs
		})
	}()
}

// FeedbackQuestions: the open follow-up questions as last fetched (no network).
func (l *Launcher) FeedbackQuestions() []FeedbackQuestion {
	code := l.host.Config().Code
	l.mu.Lock()
	defer l.mu.Unlock()
	if !l.fb.allowed || l.fb.code != code {
		return []FeedbackQuestion{}
	}
	return append([]FeedbackQuestion{}, l.fb.questions...)
}

// device returns the random id of this installation (made once, kept in the config).
func (l *Launcher) device() string {
	if d := l.host.Config().Device; len(d) == 32 {
		return d
	}
	d := randomHex(16)
	l.host.Update(func(c *Config) {
		if len(c.Device) != 32 {
			c.Device = d
		}
	})
	return l.host.Config().Device
}

func (l *Launcher) feedbackAllowed() bool {
	cfg := l.host.Config()
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.fb.allowed && l.fb.code == cfg.Code
}

// FeedbackPreview collects the attachments for the window. Nothing leaves the computer.
func (l *Launcher) FeedbackPreview() (string, []FeedbackItem) {
	cfg := l.host.Config()
	l.mu.Lock()
	info := FeedbackVersionInfo{Catalog: l.cat, CatalogErr: l.catErr, Checked: l.upChecked, Result: l.upResult}
	l.mu.Unlock()
	items := CollectFeedback(cfg.WoW, cfg.Code, info)
	id := randomHex(12)
	l.set(func() {
		if l.fb.preview == nil {
			l.fb.preview = map[string][]FeedbackItem{}
		}
		l.fb.preview[id] = items
		l.fb.order = append(l.fb.order, id)
		for len(l.fb.order) > 3 {
			delete(l.fb.preview, l.fb.order[0])
			l.fb.order = l.fb.order[1:]
		}
	})
	return id, items
}

// FeedbackPrepare builds the exact report from the form and a preview. Nothing is sent.
func (l *Launcher) FeedbackPrepare(f FeedbackForm) (*FeedbackReady, error) {
	l.mu.Lock()
	items, ok := l.fb.preview[f.Preview]
	l.mu.Unlock()
	if !ok {
		return nil, errors.New("Vorschau abgelaufen, bitte neu öffnen / preview expired")
	}
	r, err := BuildFeedback(f, items, l.host.Config().Code)
	if err != nil {
		return nil, err
	}
	l.set(func() { l.fb.ready = map[string]*FeedbackReady{r.ID: r} }) // only the newest can be sent
	return r, nil
}

// FeedbackSend sends a prepared report (the click on "Senden"). Each one only once.
func (l *Launcher) FeedbackSend(readyID string) (string, error) {
	if !l.feedbackAllowed() {
		return "", errors.New("Feedback ist für diese Gruppe nicht freigeschaltet / not enabled for this group")
	}
	l.mu.Lock()
	r := l.fb.ready[readyID]
	delete(l.fb.ready, readyID)
	l.mu.Unlock()
	if r == nil {
		return "", errors.New("nichts zum Senden vorbereitet / nothing prepared")
	}
	cfg := l.host.Config()
	id, err := SendFeedback(cfg.feedbackServer(), cfg.Code, l.device(), r.body)
	if err != nil {
		l.log("Feedback nicht gesendet: " + err.Error())
		l.set(func() { l.fb.ready = map[string]*FeedbackReady{r.ID: r} }) // "Senden" again may retry
		return "", err
	}
	l.log("Feedback gesendet: " + id) // never the content
	// Remember the number for follow-up questions; an answer closes its question here at once.
	l.host.Update(func(c *Config) {
		c.FeedbackSent = rememberSent(c.FeedbackSent, SentFeedback{ID: id, Kind: r.Kind, Addon: r.Addon, T: time.Now().Unix()})
	})
	l.set(func() {
		l.fb.last = id
		if a := r.Answer; a != nil {
			keep := l.fb.questions[:0:0]
			for _, q := range l.fb.questions {
				if q.ID != a.Auf || q.Frage != a.Frage {
					keep = append(keep, q)
				}
			}
			l.fb.questions = keep
		}
	})
	return id, nil
}

func (l *Launcher) feedbackRoutes(mux *http.ServeMux) {
	reply := func(w http.ResponseWriter, v any, err error) {
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	post := func(path string, max int64, f func(w http.ResponseWriter, r *http.Request, dec *json.Decoder)) {
		mux.HandleFunc(path, func(w http.ResponseWriter, r *http.Request) {
			if r.Method != http.MethodPost {
				http.Error(w, "POST", http.StatusMethodNotAllowed)
				return
			}
			if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
				http.Error(w, "json", http.StatusUnsupportedMediaType)
				return
			}
			if !l.feedbackAllowed() {
				http.Error(w, "Feedback ist für diese Gruppe nicht freigeschaltet", http.StatusForbidden)
				return
			}
			f(w, r, json.NewDecoder(http.MaxBytesReader(w, r.Body, max)))
		})
	}
	post("/api/feedback/preview", 1024, func(w http.ResponseWriter, r *http.Request, _ *json.Decoder) {
		id, items := l.FeedbackPreview()
		reply(w, map[string]any{"id": id, "items": items}, nil)
	})
	post("/api/feedback/prepare", 8<<20, func(w http.ResponseWriter, r *http.Request, dec *json.Decoder) {
		var f FeedbackForm
		if err := dec.Decode(&f); err != nil {
			reply(w, nil, err)
			return
		}
		rd, err := l.FeedbackPrepare(f)
		reply(w, rd, err)
	})
	post("/api/feedback/questions", 1024, func(w http.ResponseWriter, r *http.Request, _ *json.Decoder) {
		reply(w, map[string]any{"items": l.FeedbackQuestions()}, nil)
	})
	post("/api/feedback/send", 1024, func(w http.ResponseWriter, r *http.Request, dec *json.Decoder) {
		var req struct {
			Ready string `json:"ready"`
		}
		if err := dec.Decode(&req); err != nil {
			reply(w, nil, err)
			return
		}
		id, err := l.FeedbackSend(req.Ready)
		reply(w, map[string]string{"id": id}, err)
	})
}
