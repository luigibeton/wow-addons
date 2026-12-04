package main

// -serve 127.0.0.1:PORT: only the launcher page and its API, without tray and sync
// (development, screenshots of the window). Dialogs are not available in this mode.

import (
	"fmt"
	"os"
	"os/signal"
)

type serveHost struct {
	path string
	cfg  Config
}

func (h *serveHost) Config() Config { return h.cfg }
func (h *serveHost) Update(f func(c *Config)) {
	f(&h.cfg)
	_ = saveConfig(h.path, h.cfg)
}
func (h *serveHost) Sync() SyncStatus           { return SyncStatus{} }
func (h *serveHost) SyncNow()                   {}
func (h *serveHost) PickWoW()                   {}
func (h *serveHost) ChangeCode()                {}
func (h *serveHost) CopyCode() error            { return CopyToClipboard(h.cfg.Code) }
func (h *serveHost) SetAutostart(on bool) error { return nil }
func (h *serveHost) Autostart() bool            { return AutostartEnabled() }
func (h *serveHost) OpenLog()                   {}
func (h *serveHost) Restart()                   {}
func (h *serveHost) Notify(msg string)          { fmt.Println(msg) }

func serveMain(path string, cfg Config, addr, api, token string) {
	h := &serveHost{path: path, cfg: cfg}
	l := NewLauncher(h, api, "", func(s string) { fmt.Println(s) })
	if token != "" {
		l.token = token
	}
	url, err := l.Serve(addr)
	if err != nil {
		fail(false, err)
	}
	fmt.Println("Launcher:", url)
	go l.Check()
	if done := CleanupOldFiles(cfg.WoW, path); len(done) > 0 {
		l.SetCleaned(done)
	}
	c := make(chan os.Signal, 1)
	signal.Notify(c, os.Interrupt)
	<-c
}
