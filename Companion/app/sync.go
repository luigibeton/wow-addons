package main

// Sync engine: upload own characters, fetch the group, write QuestbondData.

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"sort"
	"strings"
	"time"
)

type remoteEntry struct {
	V  int    `json:"v"`
	CT string `json:"ct"`
	T  int64  `json:"t"`
}

type Engine struct {
	Server string
	WoW    string
	Group  *Group
	HTTP   *http.Client
	Log    func(string)
	Now    func() time.Time

	serverV  map[string]int // char id -> version on the server (last fetch / upload)
	uploaded map[string]int // char id -> version we uploaded or saw accepted
	svStamp  map[string]string
	Friends  []string // names from the last fetch (not own)
	Own      []string
	LastSync time.Time // last successful fetch
	LastUp   time.Time // last accepted upload
	LastErr  string
}

func NewEngine(server, wow string, g *Group) *Engine {
	return &Engine{Server: strings.TrimRight(server, "/"), WoW: wow, Group: g,
		HTTP: &http.Client{Timeout: 20 * time.Second}, Log: func(string) {}, Now: time.Now,
		serverV: map[string]int{}, uploaded: map[string]int{}, svStamp: map[string]string{}}
}

func (e *Engine) do(method, path string, body any, out any) error {
	var rd io.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	req, err := http.NewRequest(method, e.Server+path, rd)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "Questbond-Launcher/"+Version)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := e.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if resp.StatusCode != 200 {
		return fmt.Errorf("Server %s: %d %s", path[:min(len(path), 12)], resp.StatusCode, strings.TrimSpace(string(b)))
	}
	return json.Unmarshal(b, out)
}

// SavedVariablesChanged reports whether any account's Questbond.lua changed since the
// last call. A file is only taken once it is at least `settle` old (the client writes it at
// logout and /reload).
func (e *Engine) SavedVariablesChanged(settle time.Duration) bool {
	changed := false
	for _, acc := range Accounts(e.WoW) {
		st, err := os.Stat(acc.SVPath)
		if err != nil {
			continue
		}
		if e.Now().Sub(st.ModTime()) < settle {
			continue
		}
		stamp := fmt.Sprintf("%d/%d", st.ModTime().UnixNano(), st.Size())
		if e.svStamp[acc.SVPath] != stamp {
			e.svStamp[acc.SVPath] = stamp
			changed = true
		}
	}
	return changed
}

// Upload sends every own character whose version is newer than what the server has.
func (e *Engine) Upload() (int, error) {
	n := 0
	var firstErr error
	own := map[string]bool{}
	for _, acc := range Accounts(e.WoW) {
		if MigrateSavedVariables(acc) {
			e.Log(fmt.Sprintf("Konto %s: SavedVariables von Hearthbound nach Questbond übernommen", acc.Name))
		}
		snaps, err := OwnSnapshots(e.WoW, acc)
		if err != nil {
			if !os.IsNotExist(err) {
				e.Log(fmt.Sprintf("Konto %s: SavedVariables nicht lesbar (%v)", acc.Name, err))
			}
			continue
		}
		for _, s := range snaps {
			own[s.Name] = true
			cid := e.Group.CharID(s.Name)
			if s.V <= e.serverV[cid] || s.V <= e.uploaded[cid] {
				continue
			}
			cid, ct := e.Group.Seal(s.Name, s.Wire, s.V)
			var res struct {
				Stored bool `json:"stored"`
				V      int  `json:"v"`
			}
			if err := e.do("PUT", "/g/"+e.Group.ID+"/"+cid, map[string]any{"v": s.V, "ct": ct}, &res); err != nil {
				if firstErr == nil {
					firstErr = err
				}
				continue
			}
			e.uploaded[cid] = s.V
			e.serverV[cid] = max(e.serverV[cid], res.V)
			if res.Stored {
				n++
				e.LastUp = e.Now()
				e.Log(fmt.Sprintf("hochgeladen: %s (Version %d)", s.Name, s.V))
			} else if res.V > s.V {
				e.Log(fmt.Sprintf("%s: Server hat neuere Version %d, das Addon springt beim nächsten Login darüber", s.Name, res.V))
			}
		}
	}
	e.Own = sortedKeys(own)
	return n, firstErr
}

// Fetch downloads the group and writes Data.lua. Returns whether Data.lua changed.
func (e *Engine) Fetch() (bool, error) {
	var res struct {
		Chars map[string]remoteEntry `json:"chars"`
	}
	if err := e.do("GET", "/g/"+e.Group.ID, nil, &res); err != nil {
		return false, err
	}
	snaps := map[string]string{}
	own := map[string]bool{}
	for _, n := range e.Own {
		own[n] = true
	}
	var friends []string
	// The fetch is the server truth: forget what we think we uploaded, so a write that got
	// lost (KV is eventually consistent, last writer wins) is sent again next time.
	e.serverV = map[string]int{}
	e.uploaded = map[string]int{}
	for cid, r := range res.Chars {
		name, wire, err := e.Group.Open(cid, r.V, r.CT)
		if err != nil {
			continue // not ours or tampered: ignore
		}
		e.serverV[cid] = r.V
		snaps[name] = wire
		if !own[name] {
			friends = append(friends, name)
		}
	}
	sort.Strings(friends)
	e.Friends = friends
	e.LastSync = e.Now()
	changed, err := WriteData(e.WoW, snaps, e.Now())
	if changed {
		e.Log(fmt.Sprintf("QuestbondData aktualisiert: %d Stände (%s). Wirkt beim nächsten Login oder /reload.",
			len(snaps), strings.Join(sortedKeys(toSet(snaps)), ", ")))
	}
	return changed, err
}

// ErrNoQuestbond: the sync only runs while Questbond is installed (nothing to upload, and
// QuestbondData would be written for nobody).
var ErrNoQuestbond = errors.New("Questbond ist nicht installiert")

// Cycle = upload, fetch (also learns server versions), upload again if the fetch showed the
// server is behind (lost or not yet visible write), fetch once more if that uploaded.
func (e *Engine) Cycle() error {
	if !QuestbondInstalled(e.WoW) {
		e.LastErr = ""
		return ErrNoQuestbond
	}
	_, err1 := e.Upload()
	_, err2 := e.Fetch()
	if err2 == nil {
		if n, _ := e.Upload(); n > 0 {
			_, err2 = e.Fetch()
		}
	}
	if err1 != nil {
		e.LastErr = err1.Error()
		return err1
	}
	if err2 != nil {
		e.LastErr = err2.Error()
		return err2
	}
	e.LastErr = ""
	return nil
}

func sortedKeys(m map[string]bool) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

func toSet(m map[string]string) map[string]bool {
	s := map[string]bool{}
	for k := range m {
		s[k] = true
	}
	return s
}
