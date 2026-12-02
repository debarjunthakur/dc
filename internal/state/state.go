// Package state keeps what hpt remembers between runs: the folder chosen for a
// command and name, and the folders agents were last used in.
//
// Both are small line files, tab separated with the path last, so a path may hold
// anything but a newline. Writes go through a lock file and a rename, so shells
// running at the same time neither lose entries nor read half a file.
package state

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"
)

const (
	maxRecent = 200
	staleLock = 2 * time.Second // writes take milliseconds: an older lock was left by a crash
	patience  = 10 * time.Second
)

// Default returns the folder saved for "hpt command name". Names ignore case.
func Default(file, command, name string) (string, bool) {
	lines, _ := read(file)
	for _, line := range lines {
		if f := strings.SplitN(line, "\t", 3); len(f) == 3 && f[0] == command && strings.EqualFold(f[1], name) {
			return f[2], true
		}
	}
	return "", false
}

// SetDefault saves the folder to open for "hpt command name".
func SetDefault(file, command, name, path string) error {
	return update(file, func(lines []string) []string {
		return append(without(lines, command, name), command+"\t"+strings.ToLower(name)+"\t"+path)
	})
}

// Forget removes the saved folder for "hpt command name".
func Forget(file, command, name string) error {
	if _, ok := Default(file, command, name); !ok {
		return nil
	}
	return update(file, func(lines []string) []string { return without(lines, command, name) })
}

func without(lines []string, command, name string) []string {
	return slices.DeleteFunc(lines, func(line string) bool {
		f := strings.SplitN(line, "\t", 3)
		return len(f) == 3 && f[0] == command && strings.EqualFold(f[1], name)
	})
}

// Visit is the last agent used in a folder.
type Visit struct {
	Path, Tool string
	Time       time.Time
}

func (v Visit) line() string {
	return v.Tool + "\t" + strconv.FormatInt(v.Time.Unix(), 10) + "\t" + v.Path
}

// Record notes that tool was used in path. Each folder has one entry.
func Record(file, path, tool string, when time.Time) error {
	if strings.ContainsAny(path, "\n\r") {
		return nil
	}
	return update(file, func(lines []string) []string {
		lines = slices.DeleteFunc(lines, func(line string) bool {
			f := strings.SplitN(line, "\t", 3)
			return len(f) != 3 || f[2] == path
		})
		lines = append([]string{Visit{path, tool, when}.line()}, lines...)
		return lines[:min(len(lines), maxRecent)]
	})
}

// Recents returns the recorded folders, newest first.
func Recents(file string) []Visit {
	var out []Visit
	lines, _ := read(file)
	for _, line := range lines {
		f := strings.SplitN(line, "\t", 3)
		if len(f) != 3 {
			continue
		}
		if sec, err := strconv.ParseInt(f[1], 10, 64); err == nil {
			out = append(out, Visit{Path: f[2], Tool: f[0], Time: time.Unix(sec, 0)})
		}
	}
	slices.SortStableFunc(out, func(a, b Visit) int { return b.Time.Compare(a.Time) })
	return out
}

// read returns the file's lines; a file that does not exist yet has none.
func read(file string) ([]string, error) {
	var b []byte
	var err error
	for range 50 { // Windows refuses an open that meets the rename of a writer
		if b, err = os.ReadFile(file); err == nil || errors.Is(err, fs.ErrNotExist) {
			break
		}
		time.Sleep(2 * time.Millisecond)
	}
	if errors.Is(err, fs.ErrNotExist) {
		err = nil
	}
	return strings.FieldsFunc(string(b), func(c rune) bool { return c == '\n' || c == '\r' }), err
}

// update rewrites file with what change makes of its lines.
func update(file string, change func([]string) []string) error {
	dir := filepath.Dir(file)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	lock := file + ".lock"
	for deadline := time.Now().Add(patience); ; time.Sleep(3 * time.Millisecond) {
		f, err := os.OpenFile(lock, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
		if err == nil {
			f.Close()
			break
		}
		if fi, statErr := os.Stat(lock); statErr == nil && time.Since(fi.ModTime()) > staleLock {
			os.Remove(lock)
		} else if time.Now().After(deadline) {
			return fmt.Errorf("%s is busy: %w", file, err)
		}
	}
	defer os.Remove(lock)

	old, err := read(file)
	if err != nil { // writing now would throw away what we could not read
		return err
	}
	tmp, err := os.CreateTemp(dir, filepath.Base(file)+".tmp*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name()) // fails once renamed, which is the point
	for _, line := range change(old) {
		if _, err := tmp.WriteString(line + "\n"); err != nil {
			tmp.Close()
			return err
		}
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	for range 200 { // Windows: a reader holding the file delays the rename
		if err = os.Rename(tmp.Name(), file); err == nil {
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	return err
}
