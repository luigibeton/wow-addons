//go:build windows

package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

const runKey = `Software\Microsoft\Windows\CurrentVersion\Run`
const runValue = "Questbond"

// Run entries of the app's old names (Hearthbound 0.4.x, GruppenStand up to 0.3.1).
var oldRunValues = []string{"Hearthbound", "GruppenStand"}

const autostartLabel = "Mit Windows starten"

var instanceMutex windows.Handle

// lockFile is only used on macOS/Linux (flock); declared here so the tests build everywhere.
var lockFile *os.File

// SingleInstance returns false if another copy is already running (named mutex per user
// session; released by Windows when the process ends).
func SingleInstance(string) bool {
	h, err := windows.CreateMutex(nil, false, windows.StringToUTF16Ptr(`Local\QuestbondCompanion`))
	if errors.Is(err, windows.ERROR_ALREADY_EXISTS) {
		if h != 0 {
			windows.CloseHandle(h)
		}
		return false
	}
	instanceMutex = h
	return true
}

// ReleaseInstance gives the mutex back (before the app restarts itself after an update).
func ReleaseInstance() {
	if instanceMutex != 0 {
		windows.CloseHandle(instanceMutex)
		instanceMutex = 0
	}
}

// SetAutostart writes or removes HKCU\...\Run\Questbond (no admin rights needed).
func SetAutostart(enable bool, exe string) error {
	k, _, err := registry.CreateKey(registry.CURRENT_USER, runKey, registry.SET_VALUE|registry.QUERY_VALUE)
	if err != nil {
		return err
	}
	defer k.Close()
	// Remove the entries of the old names (they pointed to Hearthbound.exe / GruppenStand-App.exe).
	for _, old := range oldRunValues {
		if err := k.DeleteValue(old); err != nil && !errors.Is(err, registry.ErrNotExist) {
			return err
		}
	}
	if !enable {
		if err := k.DeleteValue(runValue); err != nil && !errors.Is(err, registry.ErrNotExist) {
			return err
		}
		return nil
	}
	return k.SetStringValue(runValue, `"`+exe+`"`)
}

func AutostartEnabled() bool {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKey, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	_, _, err = k.GetStringValue(runValue)
	return err == nil
}

var (
	user32           = windows.NewLazySystemDLL("user32.dll")
	kernel32         = windows.NewLazySystemDLL("kernel32.dll")
	pOpenClipboard   = user32.NewProc("OpenClipboard")
	pCloseClipboard  = user32.NewProc("CloseClipboard")
	pEmptyClipboard  = user32.NewProc("EmptyClipboard")
	pSetClipboardDat = user32.NewProc("SetClipboardData")
	pGlobalAlloc     = kernel32.NewProc("GlobalAlloc")
	pGlobalLock      = kernel32.NewProc("GlobalLock")
	pGlobalUnlock    = kernel32.NewProc("GlobalUnlock")
	pGlobalFree      = kernel32.NewProc("GlobalFree")
	pMoveMemory      = kernel32.NewProc("RtlMoveMemory")
)

// CopyToClipboard puts text into the Windows clipboard (CF_UNICODETEXT).
func CopyToClipboard(text string) error {
	u, err := windows.UTF16FromString(text)
	if err != nil {
		return err
	}
	if r, _, e := pOpenClipboard.Call(0); r == 0 {
		return e
	}
	defer pCloseClipboard.Call()
	pEmptyClipboard.Call()
	const gmemMoveable, cfUnicodeText = 0x0002, 13
	size := uintptr(len(u) * 2)
	h, _, e := pGlobalAlloc.Call(gmemMoveable, size)
	if h == 0 {
		return e
	}
	p, _, e := pGlobalLock.Call(h)
	if p == 0 {
		pGlobalFree.Call(h)
		return e
	}
	pMoveMemory.Call(p, uintptr(unsafe.Pointer(&u[0])), size)
	pGlobalUnlock.Call(h)
	if r, _, e := pSetClipboardDat.Call(cfUnicodeText, h); r == 0 {
		pGlobalFree.Call(h)
		return e
	}
	return nil // the clipboard owns h now
}

func OpenFile(path string) error {
	return exec.Command("rundll32", "url.dll,FileProtocolHandler", path).Start()
}

func TrayIcon() []byte { return IconICO() }

// oldExeNames: processes of the predecessors (Hearthbound 0.4.x, GruppenStand up to 0.3.1).
var oldExeNames = []string{"hearthbound.exe", "gruppenstand-app.exe"}

// KillOldApps ends running old apps (they would keep writing their data addon).
func KillOldApps() []string {
	snap, err := windows.CreateToolhelp32Snapshot(windows.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return nil
	}
	defer windows.CloseHandle(snap)
	var done []string
	var pe windows.ProcessEntry32
	pe.Size = uint32(unsafe.Sizeof(pe))
	self := uint32(os.Getpid())
	for err = windows.Process32First(snap, &pe); err == nil; err = windows.Process32Next(snap, &pe) {
		name := windows.UTF16ToString(pe.ExeFile[:])
		if pe.ProcessID == self {
			continue
		}
		for _, old := range oldExeNames {
			if strings.EqualFold(name, old) {
				h, err := windows.OpenProcess(windows.PROCESS_TERMINATE, false, pe.ProcessID)
				if err != nil {
					continue
				}
				if windows.TerminateProcess(h, 0) == nil {
					done = append(done, "Prozess "+name+" beendet")
				}
				windows.CloseHandle(h)
			}
		}
	}
	return done
}

// RemoveOldAutostart deletes the Run entries of the old names (also done by SetAutostart;
// here to report it).
func RemoveOldAutostart() []string {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKey, registry.SET_VALUE|registry.QUERY_VALUE)
	if err != nil {
		return nil
	}
	defer k.Close()
	var done []string
	for _, old := range oldRunValues {
		if _, _, err := k.GetStringValue(old); err == nil && k.DeleteValue(old) == nil {
			done = append(done, `Autostart „`+old+`“`)
		}
	}
	return done
}

// osVersion for feedback reports, e.g. "Windows 10.0.22631" (RtlGetVersion, no console).
func osVersion() string {
	v := windows.RtlGetVersion()
	return fmt.Sprintf("Windows %d.%d.%d", v.MajorVersion, v.MinorVersion, v.BuildNumber)
}
