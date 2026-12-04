package main

import (
	"bytes"
	"encoding/binary"
	"image/png"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestIconICO(t *testing.T) {
	ico := IconICO()
	var hdr [3]uint16
	binary.Read(bytes.NewReader(ico), binary.LittleEndian, &hdr)
	if hdr != [3]uint16{0, 1, 2} {
		t.Fatalf("header %v", hdr)
	}
	for i, want := range []int{16, 32} {
		e := ico[6+16*i:]
		size := binary.LittleEndian.Uint32(e[8:])
		off := binary.LittleEndian.Uint32(e[12:])
		if int(e[0]) != want || int(off+size) > len(ico) {
			t.Fatalf("entry %d: w=%d off=%d size=%d len=%d", i, e[0], off, size, len(ico))
		}
		dib := ico[off:]
		if binary.LittleEndian.Uint32(dib) != 40 || int32(binary.LittleEndian.Uint32(dib[8:])) != int32(2*want) {
			t.Fatal("bad DIB header")
		}
		if int(size) != 40+want*want*4+((want+31)/32)*4*want {
			t.Fatalf("size %d", size)
		}
	}
	img, err := png.Decode(bytes.NewReader(IconPNG()))
	if err != nil || img.Bounds().Dx() != 44 {
		t.Fatal(err)
	}
	// centre of the "!" is gold, corner transparent
	if _, _, _, a := img.At(0, 0).RGBA(); a != 0 {
		t.Fatal("corner not transparent")
	}
	if r, g, _, _ := img.At(22, 15).RGBA(); r>>8 != 0xff || g>>8 != 0xd2 {
		t.Fatal("no gold bar")
	}
}

func TestRotatingLog(t *testing.T) {
	path := filepath.Join(t.TempDir(), "companion.log")
	l, err := OpenLog(path, 200)
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 20; i++ {
		l.Printf("Zeile %02d %s", i, strings.Repeat("x", 20))
	}
	l.Close()
	cur, _ := os.ReadFile(path)
	old, _ := os.ReadFile(path + ".1")
	if len(cur) > 200 || len(old) > 200 || len(old) == 0 {
		t.Fatalf("sizes %d %d", len(cur), len(old))
	}
	if !strings.Contains(string(cur), "Zeile 19") {
		t.Fatal("last line missing")
	}
	if _, err := os.Stat(path + ".2"); err == nil {
		t.Fatal("more than one old generation")
	}
}

func TestSingleInstance(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("named mutex: tested by hand")
	}
	dir := t.TempDir()
	if !SingleInstance(dir) {
		t.Fatal("first instance refused")
	}
	held := lockFile
	if SingleInstance(dir) {
		t.Fatal("second instance allowed")
	}
	held.Close()
}

func TestMenuTexts(t *testing.T) {
	if friendsLine(nil) != "Freunde: keine" {
		t.Fatal(friendsLine(nil))
	}
	if got := friendsLine([]string{"A-R", "B-R", "C-R", "D-R"}); got != "Freunde: 4 (A-R, B-R, C-R, …)" {
		t.Fatal(got)
	}
	if when(time.Time{}) != "–" || when(time.Now()) != time.Now().Format("15:04") {
		t.Fatal("when")
	}
	if !strings.Contains(when(time.Now().AddDate(0, 0, -3)), ".") {
		t.Fatal("older date without day")
	}
}
