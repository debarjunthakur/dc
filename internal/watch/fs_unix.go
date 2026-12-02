//go:build !windows

package watch

import (
	"errors"
	"os"
	"strings"
	"syscall"

	"github.com/fsnotify/fsnotify"
)

// fsWatcher uses inotify (Linux) or kqueue (macOS) through fsnotify. Neither watches
// trees, so the daemon adds every folder one by one.
type fsWatcher struct {
	fsw    *fsnotify.Watcher
	events chan string
}

// New starts a watcher for the given roots.
func New(roots []string, excludes map[string]bool) (Watcher, error) {
	fsw, err := fsnotify.NewWatcher()
	if err != nil {
		return nil, err
	}
	w := &fsWatcher{fsw: fsw, events: make(chan string, 1024)}
	go w.pump(roots, excludes)
	return w, nil
}

func (w *fsWatcher) pump(roots []string, excludes map[string]bool) {
	defer close(w.events)
	for {
		select {
		case ev, ok := <-w.fsw.Events:
			if !ok {
				return
			}
			if ev.Op&(fsnotify.Create|fsnotify.Remove|fsnotify.Rename) != 0 && !Excluded(ev.Name, roots, excludes) {
				w.events <- ev.Name
			}
		case err, ok := <-w.fsw.Errors:
			if !ok {
				return
			}
			if errors.Is(err, fsnotify.ErrEventOverflow) {
				w.events <- Overflow
			}
		}
	}
}

func (w *fsWatcher) Add(dir string) error {
	err := w.fsw.Add(dir)
	if errors.Is(err, syscall.ENOSPC) || errors.Is(err, syscall.EMFILE) || errors.Is(err, syscall.ENFILE) {
		return ErrLimit
	}
	if os.IsNotExist(err) { // folder vanished between scan and watch
		return nil
	}
	return err
}

func (w *fsWatcher) Events() <-chan string { return w.events }
func (w *fsWatcher) Close() error          { return w.fsw.Close() }

// LimitHint tells the user how to raise the platform's watch limit.
func LimitHint() string {
	if b, err := os.ReadFile("/proc/sys/fs/inotify/max_user_watches"); err == nil {
		return "inotify watch limit (fs.inotify.max_user_watches=" + strings.TrimSpace(string(b)) + ") reached; " +
			"new folders are found by a rescan every 2 minutes instead. To raise the limit (needs root, hpt never does this): " +
			"echo 'fs.inotify.max_user_watches=524288' | sudo tee /etc/sysctl.d/60-hpt.conf && sudo sysctl --system"
	}
	return "open file limit reached (each watched folder uses one file descriptor); " +
		"new folders are found by a rescan every 2 minutes instead. Raise it with: ulimit -n 65536"
}
