package picker

import (
	"fmt"
	"strconv"
)

const help = "Enter or click: choose   Up/Down, j/k, wheel: move   Esc or q: cancel"

// model is the list on screen: a title, as many items as fit, a line of help.
type model struct {
	title         string
	items         []string
	width, height int
	sel, top      int
	typed         int // the number being typed
	pressed       int // screen row of a held mouse button, 0 for none
}

func (m *model) rows() int { return max(1, min(len(m.items), m.height-2)) }

func (m *model) resize(width, height int) {
	m.width, m.height = width, height
	m.scroll()
}

// scroll keeps the selection on screen.
func (m *model) scroll() {
	rows := m.rows()
	m.top = min(m.top, m.sel, len(m.items)-rows)
	m.top = max(m.top, m.sel-rows+1, 0)
}

func (m *model) move(to int) {
	m.sel = max(0, min(to, len(m.items)-1))
	m.scroll()
}

// handle applies one event. done means the list is finished; ok that sel was chosen.
func (m *model) handle(e event) (done, ok bool) {
	if e.kind != evDigit {
		m.typed = 0
	}
	switch e.kind {
	case evUp, evWheelUp:
		m.move(m.sel - 1)
	case evDown, evWheelDown:
		m.move(m.sel + 1)
	case evEnter:
		return true, true
	case evCancel:
		return true, false
	case evDigit: // digits build a number: 1 then 2 is row 12 when there is one
		n := m.typed*10 + e.n
		if n < 1 || n > len(m.items) {
			n = e.n
		}
		m.typed = 0
		if n >= 1 && n <= len(m.items) {
			m.typed = n
			m.move(n - 1)
		}
	case evPress:
		m.pressed = 0
		if e.row >= 1 && e.row <= m.rows() && m.top+e.row-1 < len(m.items) {
			m.pressed = e.row
			m.sel = m.top + e.row - 1
		}
	case evRelease: // chosen on release, so no stray release reaches the next program
		clicked := m.pressed != 0 && e.row == m.pressed
		m.pressed = 0
		return clicked, clicked
	}
	return false, false
}

// lines is the screen, top row first, without colours.
func (m *model) lines() []string {
	room := max(1, m.width-1)
	cut := func(s string) string {
		if r := []rune(s); len(r) > room {
			return string(r[:room])
		}
		return s
	}
	out := []string{cut(m.title)}
	digits := len(strconv.Itoa(len(m.items)))
	for i := m.top; i < m.top+m.rows() && i < len(m.items); i++ {
		mark := "  "
		if i == m.sel {
			mark = "> "
		}
		number := fmt.Sprintf("%s%*d) ", mark, digits, i+1)
		item := []rune(m.items[i])
		if space := room - len(number); len(item) > space { // the end of a path says the most
			item = append([]rune("..."), item[len(item)-max(0, space-3):]...)
		}
		out = append(out, cut(number+string(item)))
	}
	return append(out, cut(help))
}
