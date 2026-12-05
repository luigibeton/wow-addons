//go:build !windows

package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
)

const autostartLabel = "Bei Anmeldung starten"
const agentLabel = "de.questbond.companion"

var lockFile *os.File

// SingleInstance: exclusive flock on a file in the config folder (released on exit).
func SingleInstance(dir string) bool {
	_ = os.MkdirAll(dir, 0o700)
	f, err := os.OpenFile(filepath.Join(dir, "companion.lock"), os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return true
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		f.Close()
		return false
	}
	lockFile = f
	return true
}

// ReleaseInstance drops the lock (before the app restarts itself after an update).
func ReleaseInstance() {
	if lockFile != nil {
		lockFile.Close()
		lockFile = nil
	}
}

func agentPath() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "Library", "LaunchAgents", agentLabel+".plist")
}

// oldAgentPaths: LaunchAgents of the app's old names (Hearthbound 0.4.x, GruppenStand up to 0.3.1).
func oldAgentPaths() []string {
	home, _ := os.UserHomeDir()
	dir := filepath.Join(home, "Library", "LaunchAgents")
	return []string{filepath.Join(dir, "de.hearthbound.companion.plist"), filepath.Join(dir, "de.gruppenstand.companion.plist")}
}

func xmlEscape(s string) string {
	return strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;").Replace(s)
}

// SetAutostart: a LaunchAgent on macOS (no admin rights). Other systems: not supported.
func SetAutostart(enable bool, exe string) error {
	if runtime.GOOS != "darwin" {
		return nil
	}
	for _, p := range oldAgentPaths() {
		_ = os.Remove(p)
	}
	if !enable {
		if err := os.Remove(agentPath()); err != nil && !os.IsNotExist(err) {
			return err
		}
		return nil
	}
	plist := fmt.Sprintf(`<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>%s</string>
<key>ProgramArguments</key><array><string>%s</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
`, agentLabel, xmlEscape(exe))
	_ = os.MkdirAll(filepath.Dir(agentPath()), 0o755)
	return os.WriteFile(agentPath(), []byte(plist), 0o644)
}

func AutostartEnabled() bool {
	_, err := os.Stat(agentPath())
	return err == nil
}

func CopyToClipboard(text string) error {
	cmd := exec.Command("pbcopy")
	if runtime.GOOS != "darwin" {
		cmd = exec.Command("xclip", "-selection", "clipboard")
	}
	cmd.Stdin = strings.NewReader(text)
	return cmd.Run()
}

func OpenFile(path string) error {
	if runtime.GOOS == "darwin" {
		return exec.Command("open", path).Start()
	}
	return exec.Command("xdg-open", path).Start()
}

func TrayIcon() []byte { return IconPNG() }

// oldExeNames: binaries of the predecessors on macOS.
var oldExeNames = []string{"Hearthbound-mac", "Hearthbound-mac-arm64", "Hearthbound-mac-intel",
	"GruppenStand-App-mac-arm64", "GruppenStand-App-mac-intel"}

// KillOldApps ends running old apps (macOS; elsewhere there were none).
func KillOldApps() []string {
	if runtime.GOOS != "darwin" {
		return nil
	}
	var done []string
	for _, n := range oldExeNames {
		if exec.Command("pkill", "-x", n).Run() == nil {
			done = append(done, "Prozess "+n+" beendet")
		}
	}
	return done
}

// RemoveOldAutostart deletes the LaunchAgents of the old names.
func RemoveOldAutostart() []string {
	var done []string
	for _, p := range oldAgentPaths() {
		if os.Remove(p) == nil {
			done = append(done, "Autostart "+filepath.Base(p))
		}
	}
	return done
}

// osVersion for feedback reports, e.g. "macOS 14.2.1".
func osVersion() string {
	switch runtime.GOOS {
	case "darwin":
		if b, err := exec.Command("sw_vers", "-productVersion").Output(); err == nil {
			return "macOS " + strings.TrimSpace(string(b))
		}
		return "macOS"
	case "linux":
		if b, err := os.ReadFile("/etc/os-release"); err == nil {
			for _, l := range strings.Split(string(b), "\n") {
				if v, ok := strings.CutPrefix(l, "PRETTY_NAME="); ok {
					return strings.Trim(v, `"`)
				}
			}
		}
	}
	return runtime.GOOS
}
