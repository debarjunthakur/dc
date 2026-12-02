package picker

import (
	"encoding/binary"
	"testing"
)

func TestConsoleRecords(t *testing.T) {
	le := binary.LittleEndian
	key := func(vk, ch uint16, down uint32) inputRecord { // KEY_EVENT_RECORD
		r := inputRecord{eventType: keyEvent}
		le.PutUint32(r.data[0:], down)
		le.PutUint16(r.data[6:], vk)
		le.PutUint16(r.data[10:], ch)
		return r
	}
	mouse := func(y uint16, buttons, flags uint32) inputRecord { // MOUSE_EVENT_RECORD
		r := inputRecord{eventType: mouseEvent}
		le.PutUint16(r.data[0:], 4)
		le.PutUint16(r.data[2:], y)
		le.PutUint32(r.data[4:], buttons)
		le.PutUint32(r.data[12:], flags)
		return r
	}
	var held bool
	cases := []struct {
		name string
		rec  inputRecord
		want event
		ok   bool
	}{
		{"up", key(0x26, 0, 1), event{kind: evUp}, true},
		{"down", key(0x28, 0, 1), event{kind: evDown}, true},
		{"enter", key(0x0D, '\r', 1), event{kind: evEnter}, true},
		{"esc", key(0x1B, 0x1B, 1), event{kind: evCancel}, true},
		{"ctrl-c", key('C', 3, 1), event{kind: evCancel}, true},
		{"j", key('J', 'j', 1), event{kind: evDown}, true},
		{"digit", key('7', '7', 1), event{kind: evDigit, n: 7}, true},
		{"key release", key(0x0D, '\r', 0), event{}, false},
		{"press", mouse(3, 1, 0), event{kind: evPress, row: 3}, true},
		{"release", mouse(3, 0, 0), event{kind: evRelease, row: 3}, true},
		{"release of another button", mouse(3, 0, 0), event{}, false},
		{"mouse move", mouse(5, 0, 1), event{}, false},
		{"wheel up", mouse(0, 0x00780000, 4), event{kind: evWheelUp}, true},
		{"wheel down", mouse(0, 0xff880000, 4), event{kind: evWheelDown}, true},
	}
	for _, c := range cases {
		got, ok := fromRecord(c.rec, &held)
		if ok != c.ok || got != c.want {
			t.Errorf("%s: got %v %t, want %v %t", c.name, got, ok, c.want, c.ok)
		}
	}
}
