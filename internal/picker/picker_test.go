package picker

import (
	"fmt"
	"reflect"
	"strings"
	"testing"
)

func TestParseKeys(t *testing.T) {
	up, down, enter, cancel := event{kind: evUp}, event{kind: evDown}, event{kind: evEnter}, event{kind: evCancel}
	cases := map[string][]event{
		"\x1b[A": {up}, "\x1bOA": {up}, "k": {up},
		"\x1b[B": {down}, "\x1bOB": {down}, "j": {down},
		"\r": {enter}, "\n": {enter},
		"\x1b": {cancel}, "q": {cancel}, "\x03": {cancel}, "\x04": {cancel},
		"12":                {{kind: evDigit, n: 1}, {kind: evDigit, n: 2}},
		"j\x1b[B":           {down, down},
		"x\x1b[5~\x1b[1;5C": nil, // keys the list has no use for
		// SGR mouse: button;column;row, M pressed, m released (rows and columns from 1)
		"\x1b[<0;7;3M":  {{kind: evPress, row: 2}},
		"\x1b[<0;7;3m":  {{kind: evRelease, row: 2}},
		"\x1b[<64;1;1M": {{kind: evWheelUp}},
		"\x1b[<65;1;1M": {{kind: evWheelDown}},
		"\x1b[<2;1;1M":  nil, // right button
		// the older mouse report, for terminals without SGR: bytes are value+32
		"\x1b[M !$": {{kind: evPress, row: 3}},
		"\x1b[M#!$": {{kind: evRelease, row: 3}},
		"\x1b[M`!!": {{kind: evWheelUp}},
		"\x1b[Ma!!": {{kind: evWheelDown}},
	}
	for in, want := range cases {
		got, rest := parse([]byte(in))
		if !reflect.DeepEqual(got, want) || len(rest) != 0 {
			t.Errorf("%q: got %v rest %q, want %v", in, got, rest, want)
		}
	}
}

func TestParseKeepsHalfASequence(t *testing.T) {
	for _, half := range []string{"\x1b[", "\x1b[<0;7", "\x1b[M !", "\x1bO"} {
		got, rest := parse([]byte("j" + half))
		if len(got) != 1 || string(rest) != half {
			t.Errorf("%q: got %v rest %q", half, got, rest)
		}
	}
}

func names(n int) []string {
	out := make([]string, n)
	for i := range out {
		out[i] = fmt.Sprintf("/home/u/projects/item%d", i+1)
	}
	return out
}

func play(m *model, evs ...event) (done, ok bool) {
	for _, e := range evs {
		if done, ok = m.handle(e); done {
			return
		}
	}
	return
}

func TestModelMovesAndAccepts(t *testing.T) {
	m := &model{items: names(3)}
	m.resize(80, 24)
	if done, _ := play(m, event{kind: evUp}); done || m.sel != 0 {
		t.Fatalf("up at the top stays: %d", m.sel)
	}
	done, ok := play(m, event{kind: evDown}, event{kind: evDown}, event{kind: evDown}, event{kind: evEnter})
	if !done || !ok || m.sel != 2 {
		t.Fatalf("done %t ok %t sel %d", done, ok, m.sel)
	}
	if done, ok := play(m, event{kind: evCancel}); !done || ok {
		t.Fatal("cancel")
	}
}

func TestModelNumberKeys(t *testing.T) {
	m := &model{items: names(25)}
	m.resize(80, 10)
	digits := func(s string) {
		evs, _ := parse([]byte(s))
		play(m, evs...)
	}
	for typed, want := range map[string]int{"3": 3, "12": 12, "25": 25, "99": 9, "40": 4, "0": 1} {
		m.sel, m.typed = 0, 0
		digits(typed)
		if m.sel != want-1 {
			t.Errorf("typing %q selects %d, want %d", typed, m.sel+1, want)
		}
	}
	m.sel, m.typed = 0, 0
	digits("1j2") // moving starts a new number
	if m.sel != 1 {
		t.Errorf("after j, 2 selects 2, got %d", m.sel+1)
	}
}

func TestModelMouseAndScrolling(t *testing.T) {
	m := &model{items: names(30)}
	m.resize(80, 7) // title, 5 rows, help
	for range 8 {
		play(m, event{kind: evDown})
	}
	if m.sel != 8 || m.top != 4 {
		t.Fatalf("scrolled: sel %d top %d", m.sel, m.top)
	}
	play(m, event{kind: evWheelUp})
	if m.sel != 7 {
		t.Fatalf("wheel: %d", m.sel)
	}
	// row 0 is the title; row 2 shows item top+1
	if done, _ := play(m, event{kind: evPress, row: 2}); done || m.sel != 5 {
		t.Fatalf("press highlights: sel %d", m.sel)
	}
	if done, ok := play(m, event{kind: evRelease, row: 2}); !done || !ok {
		t.Fatal("releasing on the pressed row accepts")
	}
	for _, row := range []int{0, 6, 99} {
		if done, _ := play(m, event{kind: evPress, row: row}, event{kind: evRelease, row: row}); done {
			t.Errorf("a click on row %d is not on an item", row)
		}
	}
	if done, _ := play(m, event{kind: evPress, row: 1}, event{kind: evRelease, row: 2}); done {
		t.Error("dragging to another row cancels the click")
	}
}

func TestViewFitsTheTerminal(t *testing.T) {
	m := &model{title: "Pick one", items: names(30)}
	m.resize(24, 6)
	lines := m.lines()
	if len(lines) != 6 {
		t.Fatalf("%d lines for a 6-line terminal: %q", len(lines), lines)
	}
	for _, l := range lines {
		if n := len([]rune(l)); n >= 24 {
			t.Errorf("line too wide (%d): %q", n, l)
		}
	}
	if !strings.HasPrefix(lines[1], ">  1) ...") || !strings.HasSuffix(lines[1], "projects/item1") {
		t.Errorf("long paths keep their end: %q", lines[1])
	}
	m.sel = 29
	m.resize(24, 6)
	if !strings.HasSuffix(m.lines()[4], "item30") {
		t.Errorf("selection must be visible: %q", m.lines())
	}
}

func TestNumberedPrompt(t *testing.T) {
	var out strings.Builder
	i, ok := Numbered(strings.NewReader("2\nrest"), &out, "Which one?", []string{"a", "b"})
	if !ok || i != 1 || !strings.Contains(out.String(), "Which one?\n  1) a\n  2) b\nPick 1-2 (Enter cancels): ") {
		t.Fatalf("%d %t %q", i, ok, out.String())
	}
}

// Windows PowerShell 5.1 with a UTF-8 console starts piped input with a byte-order mark.
func TestReadLineDropsByteOrderMark(t *testing.T) {
	r := strings.NewReader(string(rune(0xfeff)) + "2\r\ny\n")
	for _, want := range []string{"2", "y"} {
		if got, ok := ReadLine(r); !ok || got != want {
			t.Errorf("got %q %t, want %q", got, ok, want)
		}
	}
}
