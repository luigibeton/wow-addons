//go:build !windows

package main

// Outside Windows the launcher page opens in the default browser (the window is a WebView2
// window on Windows only; macOS is used for development).
func OpenWindow(url, dataDir string) { _ = OpenFile(url) }
