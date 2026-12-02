// Package config resolves hpt's directories and reads its small settings files.
package config

import (
	"bufio"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

// DefaultExcludes are folder names never indexed and never descended into.
var DefaultExcludes = []string{"node_modules", ".git", ".cache", ".npm", ".Trash", "dist", "target"}

// Home returns the user's home folder.
func Home() string {
	h, err := os.UserHomeDir()
	if err != nil {
		return "."
	}
	return h
}

// DataDir holds the index cache, the socket, and the watcher log.
// Windows: %LOCALAPPDATA%\hpt, macOS: ~/Library/Application Support/hpt,
// Linux: $XDG_CONFIG_HOME/hpt or ~/.config/hpt. HPT_DATA_DIR overrides (used by tests).
func DataDir() string {
	if d := os.Getenv("HPT_DATA_DIR"); d != "" {
		return d
	}
	switch runtime.GOOS {
	case "windows":
		if d := os.Getenv("LOCALAPPDATA"); d != "" {
			return filepath.Join(d, "hpt")
		}
		return filepath.Join(Home(), "AppData", "Local", "hpt")
	case "darwin":
		return filepath.Join(Home(), "Library", "Application Support", "hpt")
	}
	return unixConfigDir()
}

// SettingsDir holds the user-edited files: roots, exclude, commands.
// Windows: %USERPROFILE%\.hpt, elsewhere ~/.config/hpt. HPT_CONFIG_DIR overrides.
func SettingsDir() string {
	if d := os.Getenv("HPT_CONFIG_DIR"); d != "" {
		return d
	}
	if runtime.GOOS == "windows" {
		return filepath.Join(Home(), ".hpt")
	}
	return unixConfigDir()
}

func unixConfigDir() string {
	if x := os.Getenv("XDG_CONFIG_HOME"); x != "" {
		return filepath.Join(x, "hpt")
	}
	return filepath.Join(Home(), ".config", "hpt")
}

// CachePath is the index cache file.
func CachePath() string { return filepath.Join(DataDir(), "index.hpt") }

// DefaultsPath holds the folders chosen for "hpt COMMAND NAME"; it is kept on uninstall.
func DefaultsPath() string { return filepath.Join(SettingsDir(), "defaults") }

// RecentPath holds the folders agents were last used in.
func RecentPath() string { return filepath.Join(DataDir(), "recent") }

// LogPath is the watcher log file.
func LogPath() string { return filepath.Join(DataDir(), "watcher.log") }

// Roots returns the folders to index: HPT_ROOTS, else the roots file, else home.
func Roots() []string {
	if env := os.Getenv("HPT_ROOTS"); env != "" {
		return cleanRoots(strings.Split(env, string(os.PathListSeparator)))
	}
	if lines := ReadLines(filepath.Join(SettingsDir(), "roots")); len(lines) > 0 {
		return cleanRoots(lines)
	}
	return []string{Home()}
}

// Excludes returns the default excluded names plus the user's exclude file (lowercased).
func Excludes() map[string]bool {
	m := map[string]bool{}
	names := append([]string{}, DefaultExcludes...)
	names = append(names, ReadLines(filepath.Join(SettingsDir(), "exclude"))...)
	for _, n := range names {
		m[strings.ToLower(n)] = true
	}
	return m
}

// ReadLines returns non-empty lines of a file with # comments and blanks removed.
// A missing file yields nil.
func ReadLines(path string) []string {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	var out []string
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimSpace(strings.TrimPrefix(sc.Text(), "\ufeff")) // Windows editors add a byte-order mark
		if i := strings.Index(line, " #"); i >= 0 {
			line = strings.TrimSpace(line[:i])
		}
		if line != "" && !strings.HasPrefix(line, "#") {
			out = append(out, line)
		}
	}
	return out
}

func cleanRoots(in []string) []string {
	var out []string
	for _, r := range in {
		r = strings.TrimSpace(r)
		if r == "~" || strings.HasPrefix(r, "~/") || strings.HasPrefix(r, `~\`) {
			r = filepath.Join(Home(), r[1:])
		}
		if r == "" {
			continue
		}
		if abs, err := filepath.Abs(r); err == nil {
			out = append(out, filepath.Clean(abs))
		}
	}
	return out
}
