package picker

import (
	"encoding/binary"
	"os"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/term"
)

// Windows delivers keys, clicks and the wheel as console input records. Reading
// them works in the old console, Windows Terminal and over SSH alike, which
// terminal escape sequences do not.

const (
	keyEvent   = 1
	mouseEvent = 2
)

// inputRecord is INPUT_RECORD; data holds a KEY_EVENT_RECORD or MOUSE_EVENT_RECORD.
type inputRecord struct {
	eventType uint16
	_         uint16
	data      [16]byte
}

var readConsoleInput = windows.NewLazySystemDLL("kernel32.dll").NewProc("ReadConsoleInputW")

// fromRecord translates one record; held remembers whether the left button is down.
func fromRecord(r inputRecord, held *bool) (event, bool) {
	le := binary.LittleEndian
	switch r.eventType {
	case keyEvent:
		if le.Uint32(r.data[0:]) == 0 { // key release
			break
		}
		switch le.Uint16(r.data[6:]) { // virtual key code
		case 0x26:
			return event{kind: evUp}, true
		case 0x28:
			return event{kind: evDown}, true
		case 0x0D:
			return event{kind: evEnter}, true
		case 0x1B:
			return event{kind: evCancel}, true
		}
		return char(rune(le.Uint16(r.data[10:])))
	case mouseEvent:
		row := int(int16(le.Uint16(r.data[2:])))
		buttons, flags := le.Uint32(r.data[4:]), le.Uint32(r.data[12:])
		switch {
		case flags == 4: // wheel: the high word is signed, positive is up
			if int32(buttons) > 0 {
				return event{kind: evWheelUp}, true
			}
			return event{kind: evWheelDown}, true
		case flags != 0 && flags != 2: // moved, or horizontal wheel; 2 is a double click
		case buttons&1 != 0:
			*held = true
			return event{kind: evPress, row: row}, true
		case *held:
			*held = false
			return event{kind: evRelease, row: row}, true
		}
	}
	return event{}, false
}

type windowsTerminal struct {
	in, out         windows.Handle
	outFile         *os.File
	inMode, outMode uint32
	held            bool
}

func openTerminal(in *os.File) (terminal, error) {
	t := &windowsTerminal{in: windows.Handle(in.Fd())}
	if err := windows.GetConsoleMode(t.in, &t.inMode); err != nil {
		return nil, err // a pipe, as under mintty without a pseudo console
	}
	f, err := os.OpenFile("CONOUT$", os.O_RDWR, 0)
	if err != nil {
		return nil, err
	}
	t.outFile, t.out = f, windows.Handle(f.Fd())
	fail := func(err error) (terminal, error) {
		f.Close()
		return nil, err
	}
	if err := windows.GetConsoleMode(t.out, &t.outMode); err != nil {
		return fail(err)
	}
	// Very old consoles refuse this; they get the numbered prompt.
	if err := windows.SetConsoleMode(t.out, t.outMode|windows.ENABLE_PROCESSED_OUTPUT|windows.ENABLE_VIRTUAL_TERMINAL_PROCESSING); err != nil {
		return fail(err)
	}
	// No line editing, echo or Ctrl-C signal; mouse on, and "quick edit" off or the console keeps the clicks.
	raw := t.inMode &^ (windows.ENABLE_ECHO_INPUT | windows.ENABLE_LINE_INPUT | windows.ENABLE_PROCESSED_INPUT |
		windows.ENABLE_QUICK_EDIT_MODE | windows.ENABLE_VIRTUAL_TERMINAL_INPUT)
	raw |= windows.ENABLE_EXTENDED_FLAGS | windows.ENABLE_MOUSE_INPUT
	if err := windows.SetConsoleMode(t.in, raw); err != nil {
		windows.SetConsoleMode(t.out, t.outMode)
		return fail(err)
	}
	return t, nil
}

func (t *windowsTerminal) Write(b []byte) (int, error) { return t.outFile.Write(b) }

func (t *windowsTerminal) read() ([]event, error) {
	var records [32]inputRecord
	var n uint32
	ok, _, err := readConsoleInput.Call(uintptr(t.in), uintptr(unsafe.Pointer(&records[0])), uintptr(len(records)), uintptr(unsafe.Pointer(&n)))
	if ok == 0 {
		return nil, err
	}
	var events []event
	for _, r := range records[:n] {
		if e, ok := fromRecord(r, &t.held); ok {
			events = append(events, e)
		}
	}
	return events, nil
}

func (t *windowsTerminal) size() (int, int) {
	w, h, err := term.GetSize(int(t.out))
	if err != nil || w <= 0 || h <= 0 {
		return 80, 24
	}
	return w, h
}

func (t *windowsTerminal) close() {
	windows.SetConsoleMode(t.in, t.inMode|windows.ENABLE_EXTENDED_FLAGS)
	windows.SetConsoleMode(t.out, t.outMode)
	t.outFile.Close()
}
