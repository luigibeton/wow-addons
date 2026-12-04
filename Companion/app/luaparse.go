package main

// Minimal reader for WoW SavedVariables files: "Name = <lua table literal>" assignments.
// Tables become *Table (string keys; numeric keys are stored as their decimal text).

import (
	"fmt"
	"strconv"
	"strings"
)

type Table struct {
	Hash  map[string]any
	Array []any
}

func (t *Table) Get(k string) any {
	if t == nil {
		return nil
	}
	return t.Hash[k]
}

func (t *Table) Sub(k string) *Table {
	v, _ := t.Get(k).(*Table)
	return v
}

func (t *Table) Num(k string) float64 {
	v, _ := t.Get(k).(float64)
	return v
}

func (t *Table) Str(k string) string {
	v, _ := t.Get(k).(string)
	return v
}

type luaParser struct {
	s   string
	pos int
}

// ParseSavedVariables returns the top-level assignments of a SavedVariables file.
func ParseSavedVariables(src string) (map[string]any, error) {
	p := &luaParser{s: src}
	out := map[string]any{}
	for {
		p.skip()
		if p.pos >= len(p.s) {
			return out, nil
		}
		name := p.ident()
		if name == "" {
			return nil, p.errf("expected name")
		}
		p.skip()
		if !p.eat('=') {
			return nil, p.errf("expected =")
		}
		v, err := p.value(0)
		if err != nil {
			return nil, err
		}
		out[name] = v
		p.skip()
		p.eat(';')
	}
}

func (p *luaParser) errf(f string, a ...any) error {
	line := 1 + strings.Count(p.s[:min(p.pos, len(p.s))], "\n")
	return fmt.Errorf("lua line %d: %s", line, fmt.Sprintf(f, a...))
}

func (p *luaParser) skip() {
	for p.pos < len(p.s) {
		c := p.s[p.pos]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
			p.pos++
		} else if strings.HasPrefix(p.s[p.pos:], "--") {
			if lvl, ok := longBracket(p.s[p.pos+2:]); ok {
				end := strings.Index(p.s[p.pos+4+lvl:], "]"+strings.Repeat("=", lvl)+"]")
				if end < 0 {
					p.pos = len(p.s)
					return
				}
				p.pos += 4 + lvl + end + 2 + lvl
			} else {
				for p.pos < len(p.s) && p.s[p.pos] != '\n' {
					p.pos++
				}
			}
		} else {
			return
		}
	}
}

// longBracket reports the level of "[==[" at the start of s.
func longBracket(s string) (int, bool) {
	if len(s) < 2 || s[0] != '[' {
		return 0, false
	}
	i := 1
	for i < len(s) && s[i] == '=' {
		i++
	}
	if i < len(s) && s[i] == '[' {
		return i - 1, true
	}
	return 0, false
}

func (p *luaParser) eat(c byte) bool {
	if p.pos < len(p.s) && p.s[p.pos] == c {
		p.pos++
		return true
	}
	return false
}

func isIdent(c byte, first bool) bool {
	return c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (!first && c >= '0' && c <= '9')
}

func (p *luaParser) ident() string {
	start := p.pos
	for p.pos < len(p.s) && isIdent(p.s[p.pos], p.pos == start) {
		p.pos++
	}
	return p.s[start:p.pos]
}

func (p *luaParser) value(depth int) (any, error) {
	if depth > 64 {
		return nil, p.errf("nesting too deep")
	}
	p.skip()
	if p.pos >= len(p.s) {
		return nil, p.errf("unexpected end")
	}
	c := p.s[p.pos]
	switch {
	case c == '{':
		return p.table(depth)
	case c == '"' || c == '\'':
		return p.quoted()
	case c == '[':
		if lvl, ok := longBracket(p.s[p.pos:]); ok {
			return p.long(lvl)
		}
	case c == '-' || c == '.' || (c >= '0' && c <= '9'):
		return p.number()
	case isIdent(c, true):
		switch w := p.ident(); w {
		case "true":
			return true, nil
		case "false":
			return false, nil
		case "nil":
			return nil, nil
		default:
			return nil, p.errf("unexpected %q", w)
		}
	}
	return nil, p.errf("unexpected %q", c)
}

func (p *luaParser) number() (any, error) {
	start := p.pos
	for p.pos < len(p.s) && strings.IndexByte("0123456789+-.eExXabcdefABCDEFinfINFnaNA", p.s[p.pos]) >= 0 {
		p.pos++
	}
	txt := p.s[start:p.pos]
	if strings.HasPrefix(txt, "0x") || strings.HasPrefix(txt, "-0x") {
		n, err := strconv.ParseInt(strings.Replace(txt, "0x", "", 1), 16, 64)
		if err != nil {
			return nil, p.errf("bad number %q", txt)
		}
		return float64(n), nil
	}
	f, err := strconv.ParseFloat(txt, 64)
	if err != nil {
		return nil, p.errf("bad number %q", txt)
	}
	return f, nil
}

func (p *luaParser) long(lvl int) (any, error) {
	p.pos += lvl + 2
	if strings.HasPrefix(p.s[p.pos:], "\r\n") {
		p.pos += 2
	} else if p.pos < len(p.s) && p.s[p.pos] == '\n' {
		p.pos++
	}
	closer := "]" + strings.Repeat("=", lvl) + "]"
	end := strings.Index(p.s[p.pos:], closer)
	if end < 0 {
		return nil, p.errf("unclosed long string")
	}
	v := p.s[p.pos : p.pos+end]
	p.pos += end + len(closer)
	return v, nil
}

func (p *luaParser) quoted() (any, error) {
	q := p.s[p.pos]
	p.pos++
	var b strings.Builder
	for p.pos < len(p.s) {
		c := p.s[p.pos]
		p.pos++
		switch {
		case c == q:
			return b.String(), nil
		case c == '\n':
			return nil, p.errf("newline in string")
		case c == '\\':
			if p.pos >= len(p.s) {
				return nil, p.errf("bad escape")
			}
			e := p.s[p.pos]
			p.pos++
			switch e {
			case 'n', '\n':
				b.WriteByte('\n')
			case 't':
				b.WriteByte('\t')
			case 'r':
				b.WriteByte('\r')
			case 'a':
				b.WriteByte(7)
			case 'b':
				b.WriteByte(8)
			case 'f':
				b.WriteByte(12)
			case 'v':
				b.WriteByte(11)
			case '\\', '"', '\'':
				b.WriteByte(e)
			case 'x':
				if p.pos+2 > len(p.s) {
					return nil, p.errf("bad \\x")
				}
				n, err := strconv.ParseUint(p.s[p.pos:p.pos+2], 16, 8)
				if err != nil {
					return nil, p.errf("bad \\x")
				}
				b.WriteByte(byte(n))
				p.pos += 2
			default:
				if e >= '0' && e <= '9' {
					n := int(e - '0')
					for i := 0; i < 2 && p.pos < len(p.s) && p.s[p.pos] >= '0' && p.s[p.pos] <= '9'; i++ {
						n = n*10 + int(p.s[p.pos]-'0')
						p.pos++
					}
					if n > 255 {
						return nil, p.errf("bad escape")
					}
					b.WriteByte(byte(n))
				} else {
					return nil, p.errf("bad escape \\%c", e)
				}
			}
		default:
			b.WriteByte(c)
		}
	}
	return nil, p.errf("unclosed string")
}

func keyString(v any) (string, bool) {
	switch k := v.(type) {
	case string:
		return k, true
	case float64:
		return strconv.FormatFloat(k, 'f', -1, 64), true
	case bool:
		return strconv.FormatBool(k), true
	}
	return "", false
}

func (p *luaParser) table(depth int) (any, error) {
	p.pos++ // {
	t := &Table{Hash: map[string]any{}}
	for {
		p.skip()
		if p.eat('}') {
			return t, nil
		}
		var key any
		hasKey := false
		if p.pos < len(p.s) && p.s[p.pos] == '[' {
			if _, long := longBracket(p.s[p.pos:]); !long {
				p.pos++
				k, err := p.value(depth + 1)
				if err != nil {
					return nil, err
				}
				p.skip()
				if !p.eat(']') {
					return nil, p.errf("expected ]")
				}
				p.skip()
				if !p.eat('=') {
					return nil, p.errf("expected =")
				}
				key, hasKey = k, true
			}
		} else if p.pos < len(p.s) && isIdent(p.s[p.pos], true) {
			save := p.pos
			w := p.ident()
			p.skip()
			if w != "true" && w != "false" && w != "nil" && p.eat('=') {
				key, hasKey = w, true
			} else {
				p.pos = save
			}
		}
		v, err := p.value(depth + 1)
		if err != nil {
			return nil, err
		}
		if hasKey {
			if ks, ok := keyString(key); ok && v != nil {
				t.Hash[ks] = v
			}
		} else {
			t.Array = append(t.Array, v)
		}
		p.skip()
		if !p.eat(',') && !p.eat(';') {
			p.skip()
			if !p.eat('}') {
				return nil, p.errf("expected , or }")
			}
			return t, nil
		}
	}
}

// LuaQuote writes s as a double-quoted Lua string that is safe for any input bytes.
func LuaQuote(s string) string {
	var b strings.Builder
	b.WriteByte('"')
	for i := 0; i < len(s); i++ {
		c := s[i]
		switch {
		case c == '"' || c == '\\':
			b.WriteByte('\\')
			b.WriteByte(c)
		case c == '\t':
			b.WriteString(`\t`)
		case c == '\n':
			b.WriteString(`\n`)
		case c < 0x20 || c == 0x7f:
			fmt.Fprintf(&b, "\\%03d", c)
		default:
			b.WriteByte(c)
		}
	}
	b.WriteByte('"')
	return b.String()
}
