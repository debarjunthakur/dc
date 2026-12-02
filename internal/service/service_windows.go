//go:build windows

package service

import (
	"os"
	"os/user"
	"path/filepath"
	"unicode/utf16"
)

// Describe says what Install will create, for the installer's confirmation list.
func Describe() string {
	return `Task Scheduler task "` + Name + `" (runs at logon, current user, no admin)`
}

// Install registers a logon task for the current user and starts it now.
func Install(exe string) error {
	u, err := user.Current()
	if err != nil {
		return err
	}
	xml := filepath.Join(os.TempDir(), "hpt-task.xml")
	if err := os.WriteFile(xml, utf16le(taskXML(exe, u.Username)), 0o600); err != nil {
		return err
	}
	defer os.Remove(xml)
	if err := run("schtasks", "/Create", "/TN", Name, "/XML", xml, "/F"); err != nil {
		return err
	}
	return run("schtasks", "/Run", "/TN", Name)
}

// utf16le encodes s as UTF-16 little endian with a byte-order mark, which schtasks requires.
func utf16le(s string) []byte {
	units := utf16.Encode([]rune(s))
	out := []byte{0xFF, 0xFE}
	for _, u := range units {
		out = append(out, byte(u), byte(u>>8))
	}
	return out
}

// Remove ends and deletes the task.
func Remove() error {
	if !Installed() {
		return nil
	}
	run("schtasks", "/End", "/TN", Name)
	return run("schtasks", "/Delete", "/TN", Name, "/F")
}

// Restart ends and re-runs the task.
func Restart() error {
	run("schtasks", "/End", "/TN", Name)
	return run("schtasks", "/Run", "/TN", Name)
}

// Installed reports whether the task exists.
func Installed() bool { return run("schtasks", "/Query", "/TN", Name) == nil }
