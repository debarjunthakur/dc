package picker

import (
	"bytes"
	"strconv"
	"strings"
)

type kind int

const (
	evUp kind = iota + 1
	evDown
	evEnter
	evCancel
	evDigit   // n
	evPress   // left button down on a screen row
	evRelease // and up again
	evWheelUp
	evWheelDown
)

type event struct {
	kind kind
	n    int // evDigit: the digit
	row  int // evPress, evRelease: screen row, from 0
}

// char is the meaning of a typed character.
func char(c rune) (event, bool) {
	switch {
	case c == 'k':
		return event{kind: evUp}, true
	case c == 'j':
		return event{kind: evDown}, true
	case c == '\r' || c == '\n':
		return event{kind: evEnter}, true
	case c == 'q' || c == 3 || c == 4: // q, Ctrl-C, Ctrl-D
		return event{kind: evCancel}, true
	case c >= '0' && c <= '9':
		return event{kind: evDigit, n: int(c - '0')}, true
	}
	return event{}, false
}

// mouse is the meaning of a terminal mouse report: button code, row from 1.
func mouse(button, y int, released bool) (event, bool) {
	switch {
	case button == 64:
		return event{kind: evWheelUp}, true
	case button == 65:
		return event{kind: evWheelDown}, true
	case button == 0 && !released:
		return event{kind: evPress, row: y - 1}, true
	case button == 0 || button == 3:
		return event{kind: evRelease, row: y - 1}, true
	}
	return event{}, false
}

// parse reads what a terminal in raw mode sends. rest is the start of an escape
// sequence that has not fully arrived. An Esc on its own cancels.
func parse(b []byte) (events []event, rest []byte) {
	add := func(e event, ok bool) {
		if ok {
			events = append(events, e)
		}
	}
	for len(b) > 0 {
		if b[0] != 0x1b {
			add(char(rune(b[0])))
			b = b[1:]
			continue
		}
		switch {
		case len(b) == 1:
			add(event{kind: evCancel}, true)
			b = nil
		case bytes.HasPrefix(b, []byte("\x1b[M")): // old mouse report: three bytes, each value+32
			if len(b) < 6 {
				return events, b
			}
			button := int(b[3]) - 32
			add(mouse(button, int(b[5])-32, button == 3))
			b = b[6:]
		case b[1] == '[':
			end := 2
			for end < len(b) && (b[end] < 0x40 || b[end] > 0x7e) {
				end++
			}
			if end == len(b) {
				return events, b
			}
			add(sequence(string(b[2:end]), b[end]))
			b = b[end+1:]
		case b[1] == 'O':
			if len(b) < 3 {
				return events, b
			}
			add(sequence("", b[2]))
			b = b[3:]
		default:
			add(event{kind: evCancel}, true)
			b = b[1:]
		}
	}
	return events, nil
}

// sequence handles "ESC [ params final".
func sequence(params string, final byte) (event, bool) {
	switch {
	case params == "" && final == 'A':
		return event{kind: evUp}, true
	case params == "" && final == 'B':
		return event{kind: evDown}, true
	case strings.HasPrefix(params, "<") && (final == 'M' || final == 'm'): // SGR mouse: <button;x;y
		f := strings.Split(params[1:], ";")
		if len(f) != 3 {
			break
		}
		button, err1 := strconv.Atoi(f[0])
		y, err2 := strconv.Atoi(f[2])
		if err1 == nil && err2 == nil {
			return mouse(button, y, final == 'm')
		}
	}
	return event{}, false
}
