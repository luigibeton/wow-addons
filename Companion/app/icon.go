package main

// The tray icon, drawn in code: a gold quest "!" on a dark blue disc.
// Windows wants ICO bytes (classic DIB entries, 16 and 32 px), macOS gets PNG.

import (
	"bytes"
	"encoding/binary"
	"image"
	"image/color"
	"image/png"
	"math"
)

func drawIcon(size int) *image.RGBA {
	img := image.NewRGBA(image.Rect(0, 0, size, size))
	s := float64(size)
	c := s / 2
	blue := color.RGBA{0x1f, 0x3a, 0x5f, 0xff}
	ring := color.RGBA{0xe8, 0xb3, 0x2c, 0xff}
	gold := color.RGBA{0xff, 0xd2, 0x4a, 0xff}
	for y := 0; y < size; y++ {
		for x := 0; x < size; x++ {
			fx, fy := float64(x)+0.5, float64(y)+0.5
			d := math.Hypot(fx-c, fy-c)
			switch {
			case d <= c-0.5-s/16:
				img.Set(x, y, blue)
			case d <= c-0.5:
				img.Set(x, y, ring)
			}
			// "!": bar from 22% to 62% height, dot at 70%-80%.
			w := s * 0.13
			if math.Abs(fx-c) <= w/2+0.01 && fy >= s*0.20 && fy <= s*0.60 {
				img.Set(x, y, gold)
			}
			if math.Hypot(fx-c, fy-s*0.75) <= w*0.65 {
				img.Set(x, y, gold)
			}
		}
	}
	return img
}

// IconPNG for macOS / Linux trays.
func IconPNG() []byte {
	var b bytes.Buffer
	_ = png.Encode(&b, drawIcon(44))
	return b.Bytes()
}

// IconICO builds an .ico with 16x16 and 32x32 32-bit DIB images (works with LoadImage on
// every Windows version, unlike PNG-compressed entries).
func IconICO() []byte {
	sizes := []int{16, 32}
	var images [][]byte
	for _, sz := range sizes {
		img := drawIcon(sz)
		var d bytes.Buffer
		hdr := struct {
			Size                       uint32
			Width, Height              int32
			Planes, BitCount           uint16
			Compression, SizeImage     uint32
			XPels, YPels, Used, Import int32
		}{40, int32(sz), int32(sz * 2), 1, 32, 0, 0, 0, 0, 0, 0}
		_ = binary.Write(&d, binary.LittleEndian, hdr)
		for y := sz - 1; y >= 0; y-- { // bottom-up BGRA
			for x := 0; x < sz; x++ {
				p := img.RGBAAt(x, y)
				d.Write([]byte{p.B, p.G, p.R, p.A})
			}
		}
		maskRow := ((sz + 31) / 32) * 4 // AND mask: all 0 (alpha channel decides)
		d.Write(make([]byte, maskRow*sz))
		images = append(images, d.Bytes())
	}
	var out bytes.Buffer
	_ = binary.Write(&out, binary.LittleEndian, []uint16{0, 1, uint16(len(sizes))})
	offset := 6 + 16*len(sizes)
	for i, sz := range sizes {
		_ = binary.Write(&out, binary.LittleEndian, struct {
			W, H, Colors, Reserved byte
			Planes, Bits           uint16
			Size, Offset           uint32
		}{byte(sz), byte(sz), 0, 0, 1, 32, uint32(len(images[i])), uint32(offset)})
		offset += len(images[i])
	}
	for _, im := range images {
		out.Write(im)
	}
	return out.Bytes()
}
