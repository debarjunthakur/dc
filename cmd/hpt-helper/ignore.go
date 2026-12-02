package main

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/index"
	"github.com/debarjunthakur/hpt/internal/ipc"
	"github.com/debarjunthakur/hpt/internal/service"
	"github.com/debarjunthakur/hpt/internal/watch"
)

// cmdIgnore adds folder names to the exclude file and drops those folders from the index.
func cmdIgnore(names []string) error {
	file := filepath.Join(config.SettingsDir(), "exclude")
	if len(names) == 0 {
		return fmt.Errorf("usage: hpt ignore NAME...  (your ignored names are in %s)", file)
	}
	for _, n := range names { // each must read back from the line-based file as the same name
		if n == "" || n == "." || n == ".." || n != strings.TrimSpace(n) || strings.ContainsAny(n, "/\\\n\r") ||
			strings.HasPrefix(n, "#") || strings.Contains(n, " #") {
			return fmt.Errorf("%q is not a folder name (give a name such as AppData, not a path)", n)
		}
	}
	if err := addExcludes(file, names); err != nil {
		return err
	}
	// A running watcher holds the old list, and would save its old index over the pruned one.
	running := ipc.Running()
	if err := stopWatcher(); err != nil {
		return err
	}
	removed, err := pruneCache()
	if err != nil {
		return err
	}
	fmt.Printf("ignoring %s: removed %d folders from the index (to undo, see %s)\n", strings.Join(names, ", "), removed, file)
	if !running {
		return nil
	}
	if !service.Installed() {
		fmt.Println("the watcher was stopped; start it again with: hpt-helper watch")
		return nil
	}
	return service.Restart()
}

// addExcludes appends the names that are not already excluded.
func addExcludes(file string, names []string) error {
	have := config.Excludes()
	var add strings.Builder
	for _, n := range names {
		if k := strings.ToLower(n); !have[k] {
			have[k] = true
			add.WriteString(n + "\n")
		}
	}
	if add.Len() == 0 {
		return nil
	}
	old, err := os.ReadFile(file)
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	text := add.String()
	if len(old) > 0 && old[len(old)-1] != '\n' {
		text = "\n" + text
	}
	if err := os.MkdirAll(filepath.Dir(file), 0o755); err != nil {
		return err
	}
	f, err := os.OpenFile(file, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		return err
	}
	if _, err := f.WriteString(text); err != nil {
		f.Close()
		return err
	}
	return f.Close()
}

// pruneCache removes excluded folders from the cache file without rescanning.
// A missing or unreadable cache needs nothing: the next scan applies the list.
func pruneCache() (int, error) {
	ix, err := index.Load(config.CachePath())
	if err != nil {
		return 0, nil
	}
	excludes := config.Excludes()
	total := len(ix.Entries)
	kept := ix.Entries[:0]
	for _, e := range ix.Entries {
		if !watch.Excluded(e.Path, ix.Roots, excludes) {
			kept = append(kept, e)
		}
	}
	ix.Entries = kept
	return total - len(kept), ix.Save(config.CachePath())
}
