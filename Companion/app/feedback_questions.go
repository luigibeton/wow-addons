package main

// Follow-up questions (stage 2 of "Feedback senden"). Only the owner sets them at the worker
// (ADMIN_TOKEN, ids from a fixed list). Together with the signed /v1/hello, with the same
// throttle and without a click, the launcher asks /v1/rueckfragen for its own report numbers:
// it sends only these numbers (at most 20, at most 60 days old), nothing else. The answer holds
// only question ids; the launcher maps them to its own localized texts and ignores unknown ids.
// A dot on "Feedback senden" shows an open question; answering is a normal report (three
// fields) linked to the number, sent only by the click on "Senden".

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"sort"
	"time"
)

// fbQuestionIDs: the fixed list, the same as RUECKFRAGEN in Companion/feedback/src/quarantine.js
// (TestQuestionIDsMatchWorker). The window has a text for each (ui/index.html, q_<id>).
var fbQuestionIDs = []string{"funktion_genau", "jedes_mal", "tl_debug", "screenshot", "geloest"}

const (
	fbQuestionMaxIDs  = 20               // = LIMITS.maxQuestionIds
	fbQuestionMaxAge  = 60 * 24 * time.Hour
	fbSentKeep        = 20               // numbers kept in the config
	fbQuestionMaxBody = 16 * 1024        // bytes of the worker's answer read at most
)

var (
	fbIDPattern      = regexp.MustCompile(`^FB-[0-9A-HJKMNP-TV-Z]{4}(-[0-9A-HJKMNP-TV-Z]{4}){3}$`)
	fbVersionPattern = regexp.MustCompile(`^v?\d{1,3}(\.\d{1,4}){0,3}$`)
)

func isQuestionID(s string) bool {
	for _, q := range fbQuestionIDs {
		if q == s {
			return true
		}
	}
	return false
}

// SentFeedback is one report this launcher sent (kept in the config for follow-up questions).
type SentFeedback struct {
	ID    string `json:"id"`
	Kind  string `json:"kind"`
	Addon string `json:"addon"`
	T     int64  `json:"t"` // unix seconds
}

// FeedbackQuestion is one open question as the window shows it: only fixed values.
type FeedbackQuestion struct {
	ID      string `json:"id"`      // the report it is about
	Frage   string `json:"frage"`   // an id of fbQuestionIDs
	Version string `json:"version"` // only for "geloest", by pattern
	Kind    string `json:"kind"`    // of the own report (config), to fill the answer form
	Addon   string `json:"addon"`
}

// questionIDs: the own report numbers that may be asked about, newest first.
func questionIDs(sent []SentFeedback, now time.Time) []string {
	s := append([]SentFeedback{}, sent...)
	sort.SliceStable(s, func(i, j int) bool { return s[i].T > s[j].T })
	var ids []string
	for _, x := range s {
		if fbIDPattern.MatchString(x.ID) && now.Sub(time.Unix(x.T, 0)) <= fbQuestionMaxAge && len(ids) < fbQuestionMaxIDs {
			ids = append(ids, x.ID)
		}
	}
	return ids
}

// rememberSent adds a sent report and keeps the newest fbSentKeep.
func rememberSent(sent []SentFeedback, x SentFeedback) []SentFeedback {
	out := append([]SentFeedback{x}, sent...)
	sort.SliceStable(out, func(i, j int) bool { return out[i].T > out[j].T })
	if len(out) > fbSentKeep {
		out = out[:fbSentKeep]
	}
	return out
}

// FetchQuestions asks the worker (signed like /v1/hello) for open questions about ids. The
// request body is exactly {"ids": [...]}; from the answer only known ids of the request and
// known question ids are kept.
func FetchQuestions(server, code, device string, ids []string, sent []SentFeedback) ([]FeedbackQuestion, error) {
	if len(ids) == 0 {
		return nil, nil
	}
	body, _ := json.Marshal(struct {
		IDs []string `json:"ids"`
	}{ids})
	resp, err := feedbackPost(server, "/v1/rueckfragen", code, device, body)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("Rückfragen: HTTP %d", resp.StatusCode)
	}
	var out struct {
		Items []struct {
			ID     string `json:"id"`
			Fragen []struct {
				Frage   string  `json:"frage"`
				Version *string `json:"version"`
			} `json:"fragen"`
		} `json:"items"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, fbQuestionMaxBody)).Decode(&out); err != nil {
		return nil, fmt.Errorf("Rückfragen: %v", err)
	}
	asked := map[string]SentFeedback{}
	for _, s := range sent {
		asked[s.ID] = s
	}
	for _, id := range ids {
		if _, ok := asked[id]; !ok {
			asked[id] = SentFeedback{ID: id}
		}
	}
	var qs []FeedbackQuestion
	for _, it := range out.Items {
		own, ok := asked[it.ID]
		if !ok || !containsFold(ids, it.ID) {
			continue // never a number this launcher did not ask about
		}
		for _, f := range it.Fragen {
			if !isQuestionID(f.Frage) || len(qs) >= 2*fbQuestionMaxIDs {
				continue
			}
			v := ""
			if f.Version != nil && fbVersionPattern.MatchString(*f.Version) && f.Frage == "geloest" {
				v = *f.Version
			}
			if f.Frage == "geloest" && v == "" {
				continue // "solved in version X" without a valid X says nothing
			}
			qs = append(qs, FeedbackQuestion{ID: it.ID, Frage: f.Frage, Version: v, Kind: own.Kind, Addon: own.Addon})
		}
	}
	return qs, nil
}
