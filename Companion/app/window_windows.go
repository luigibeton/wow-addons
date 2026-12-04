//go:build windows

package main

// The launcher window: WebView2 (preinstalled on Windows 10/11) through jchv/go-webview2,
// pure Go, no cgo. It runs on its own locked OS thread with its own message loop, next to
// the tray. Without the WebView2 runtime the page opens in the default browser.

import (
	"os"
	"path/filepath"
	"runtime"
	"sync"

	webview2 "github.com/jchv/go-webview2"
	"golang.org/x/sys/windows"
)

var (
	winMu    sync.Mutex
	winView  webview2.WebView
	user32w  = windows.NewLazySystemDLL("user32.dll")
	pShowWin = user32w.NewProc("ShowWindow")
	pFgWin   = user32w.NewProc("SetForegroundWindow")
)

// OpenWindow shows the launcher window (or brings the open one to the front).
func OpenWindow(url, dataDir string) {
	winMu.Lock()
	if w := winView; w != nil {
		winMu.Unlock()
		w.Dispatch(func() {
			h := uintptr(w.Window())
			pShowWin.Call(h, 9) // SW_RESTORE
			pFgWin.Call(h)
		})
		return
	}
	winMu.Unlock()
	ready := make(chan bool)
	go func() {
		runtime.LockOSThread()
		defer runtime.UnlockOSThread()
		_ = os.MkdirAll(dataDir, 0o700)
		w := webview2.NewWithOptions(webview2.WebViewOptions{
			AutoFocus: true,
			DataPath:  filepath.Join(dataDir, "webview2"),
			WindowOptions: webview2.WindowOptions{
				Title: "Questbond Launcher", Width: 940, Height: 760, Center: true, IconId: 1,
			},
		})
		if w == nil {
			ready <- false
			return
		}
		w.SetSize(620, 480, webview2.HintMin)
		w.Navigate(url)
		winMu.Lock()
		winView = w
		winMu.Unlock()
		ready <- true
		w.Run() // until the window is closed
		winMu.Lock()
		winView = nil
		winMu.Unlock()
	}()
	if !<-ready {
		_ = OpenFile(url) // no WebView2 runtime: default browser
	}
}
