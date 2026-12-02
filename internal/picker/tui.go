package picker

import (
	"io"
	"os"
	"os/signal"
	"strings"
	"sync"
	"syscall"
	"time"
)

// terminal is the real terminal device in raw mode, one per platform.
type terminal interface {
	io.Writer               // draws, whatever stdout has been redirected to
	read() ([]event, error) // blocks until there is input
	size() (width, height int)
	close() // puts the terminal back as it was
}

// Alternate screen, hidden cursor, no wrapping, button and wheel reports (SGR form).
const (
	enter = "\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[?1000h\x1b[?1006h"
	leave = "\x1b[?1006l\x1b[?1000l\x1b[?7h\x1b[?25h\x1b[?1049l"
)

// Pick lets the user choose one item with keys or mouse. Where the terminal
// cannot do that (not a terminal, TERM=dumb, no raw mode) it falls back to a
// numbered prompt read from in and written to out. ok is false when cancelled.
func Pick(in io.Reader, out io.Writer, title string, items []string) (int, bool) {
	if f, isFile := in.(*os.File); isFile && os.Getenv("TERM") != "dumb" {
		if t, err := openTerminal(f); err == nil {
			return show(t, title, items)
		}
	}
	return Numbered(in, out, title, items)
}

func show(t terminal, title string, items []string) (int, bool) {
	var mu sync.Mutex // guards m and the screen
	m := &model{title: title, items: items}
	draw := func() {
		var b strings.Builder
		b.WriteString("\x1b[H")
		for i, line := range m.lines() {
			if i > 0 {
				b.WriteString("\r\n")
			}
			if strings.HasPrefix(line, "> ") {
				line = "\x1b[7m" + line + "\x1b[0m"
			}
			b.WriteString(line + "\x1b[K")
		}
		b.WriteString("\x1b[J")
		io.WriteString(t, b.String())
	}
	var once sync.Once
	restore := func() { once.Do(func() { io.WriteString(t, leave); t.close() }) }

	// Ctrl-C arrives as a key in raw mode; these come from outside.
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, os.Interrupt, syscall.SIGTERM, syscall.SIGHUP)
	defer signal.Stop(signals)
	done := make(chan struct{})
	defer restore()
	// under mu, so a redraw in progress finishes before the screen is restored
	defer func() {
		mu.Lock()
		defer mu.Unlock()
		close(done)
	}()

	io.WriteString(t, enter)
	m.resize(t.size())
	draw()
	go func() { // watch for a resize: there is no signal for it everywhere
		tick := time.NewTicker(200 * time.Millisecond)
		defer tick.Stop()
		for {
			select {
			case <-done:
				return
			case <-signals:
				restore()
				os.Exit(130)
			case <-tick.C:
				mu.Lock()
				if w, h := t.size(); w != m.width || h != m.height {
					m.resize(w, h)
					select {
					case <-done:
					default:
						draw()
					}
				}
				mu.Unlock()
			}
		}
	}()

	// Input is read on this goroutine only: a reader left behind would eat the
	// first key meant for the tool that starts next.
	for {
		events, err := t.read()
		mu.Lock()
		for _, e := range events {
			if finished, ok := m.handle(e); finished {
				mu.Unlock()
				return m.sel, ok
			}
		}
		if err != nil {
			mu.Unlock()
			return 0, false
		}
		draw()
		mu.Unlock()
	}
}
