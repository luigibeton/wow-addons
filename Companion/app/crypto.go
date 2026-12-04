package main

// Group code and end-to-end encryption.
//
// The group code is 160 random bits, written as "GS-" + 32 Crockford-base32 characters in
// groups of four. Everything the server sees is derived from it with HKDF-SHA256:
//   group id  (URL)            = HKDF(code, "group-id")[:16] as hex
//   char id   (URL)            = HMAC-SHA256(HKDF(code, "char-id"), lower(name))[:16] as hex
//   content key (AES-256-GCM)  = HKDF(code, "content")
// The server stores only {version, ciphertext}. The AAD binds group, char id and version,
// so the server cannot move a blob to another character or raise its version.

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hkdf"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
)

const codeAlphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ" // Crockford base32
const codeBytes = 20

var hkdfSalt = []byte("GruppenStand/sync/v1")

type Group struct {
	ID      string
	charKey []byte
	aead    cipher.AEAD
}

func NewGroupCode() string {
	b := make([]byte, codeBytes)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return formatCode(b)
}

func formatCode(b []byte) string {
	var bits, n uint
	var out []byte
	for _, c := range b {
		bits = bits<<8 | uint(c)
		n += 8
		for n >= 5 {
			out = append(out, codeAlphabet[(bits>>(n-5))&31])
			n -= 5
		}
	}
	var parts []string
	for i := 0; i < len(out); i += 4 {
		parts = append(parts, string(out[i:min(i+4, len(out))]))
	}
	return "GS-" + strings.Join(parts, "-")
}

// ParseGroupCode accepts the code with or without "GS-", dashes, spaces, any case, and the
// usual Crockford confusions (O->0, I/L->1).
func ParseGroupCode(s string) ([]byte, error) {
	s = strings.ToUpper(strings.TrimSpace(s))
	s = strings.NewReplacer("-", "", " ", "", "_", "").Replace(s)
	if len(s) == 34 && strings.HasPrefix(s, "GS") {
		s = s[2:]
	}
	if len(s) != 32 {
		return nil, errors.New("Gruppencode hat die falsche Länge (group code has the wrong length)")
	}
	var bits, n uint
	var out []byte
	for _, c := range s {
		switch c {
		case 'O':
			c = '0'
		case 'I', 'L':
			c = '1'
		}
		i := strings.IndexRune(codeAlphabet, c)
		if i < 0 {
			return nil, fmt.Errorf("ungültiges Zeichen %q im Gruppencode (invalid character)", c)
		}
		bits = bits<<5 | uint(i)
		n += 5
		if n >= 8 {
			out = append(out, byte(bits>>(n-8)))
			n -= 8
		}
	}
	return out, nil
}

func NewGroup(code string) (*Group, error) {
	secret, err := ParseGroupCode(code)
	if err != nil {
		return nil, err
	}
	derive := func(info string) []byte {
		k, err := hkdf.Key(sha256.New, secret, hkdfSalt, info, 32)
		if err != nil {
			panic(err)
		}
		return k
	}
	block, err := aes.NewCipher(derive("content"))
	if err != nil {
		return nil, err
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	return &Group{ID: hex.EncodeToString(derive("group-id")[:16]), charKey: derive("char-id"), aead: aead}, nil
}

func (g *Group) CharID(name string) string {
	m := hmac.New(sha256.New, g.charKey)
	m.Write([]byte(strings.ToLower(name)))
	return hex.EncodeToString(m.Sum(nil)[:16])
}

type payload struct {
	Name string `json:"c"`
	Wire string `json:"s"`
}

func (g *Group) aad(cid string, v int) []byte {
	return []byte(fmt.Sprintf("gs1|%s|%s|%d", g.ID, cid, v))
}

// Seal encrypts one character snapshot; returns char id and base64(nonce || ciphertext).
func (g *Group) Seal(name, wire string, v int) (string, string) {
	cid := g.CharID(name)
	pt, _ := json.Marshal(payload{Name: name, Wire: wire})
	nonce := make([]byte, g.aead.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		panic(err)
	}
	ct := g.aead.Seal(nonce, nonce, pt, g.aad(cid, v))
	return cid, base64.StdEncoding.EncodeToString(ct)
}

// Open decrypts and checks that the name inside matches the char id.
func (g *Group) Open(cid string, v int, ct string) (name, wire string, err error) {
	raw, err := base64.StdEncoding.DecodeString(ct)
	if err != nil || len(raw) < g.aead.NonceSize()+g.aead.Overhead() {
		return "", "", errors.New("bad ciphertext")
	}
	ns := g.aead.NonceSize()
	pt, err := g.aead.Open(nil, raw[:ns], raw[ns:], g.aad(cid, v))
	if err != nil {
		return "", "", errors.New("cannot decrypt (other group code?)")
	}
	var p payload
	if err := json.Unmarshal(pt, &p); err != nil || p.Name == "" || p.Wire == "" {
		return "", "", errors.New("bad payload")
	}
	if g.CharID(p.Name) != cid {
		return "", "", errors.New("name does not match char id")
	}
	return p.Name, p.Wire, nil
}
