//go:build !windows

package picker

import (
	"errors"
	"os"

	"golang.org/x/term"
)

type unixTerminal struct {
	in, out *os.File
	state   *term.State
	pending []byte // half an escape sequence
}

func openTerminal(in *os.File) (terminal, error) {
	if !term.IsTerminal(int(in.Fd())) {
		return nil, errors.New("input is not a terminal")
	}
	out, err := os.OpenFile("/dev/tty", os.O_WRONLY, 0)
	if err != nil {
		return nil, err
	}
	state, err := term.MakeRaw(int(in.Fd()))
	if err != nil {
		out.Close()
		return nil, err
	}
	return &unixTerminal{in: in, out: out, state: state}, nil
}

func (t *unixTerminal) Write(b []byte) (int, error) { return t.out.Write(b) }

func (t *unixTerminal) read() ([]event, error) {
	buf := make([]byte, 256)
	n, err := t.in.Read(buf)
	events, rest := parse(append(t.pending, buf[:n]...))
	t.pending = rest
	return events, err
}

func (t *unixTerminal) size() (int, int) {
	w, h, err := term.GetSize(int(t.out.Fd()))
	if err != nil || w <= 0 || h <= 0 {
		return 80, 24
	}
	return w, h
}

func (t *unixTerminal) close() {
	term.Restore(int(t.in.Fd()), t.state)
	t.out.Close()
}
