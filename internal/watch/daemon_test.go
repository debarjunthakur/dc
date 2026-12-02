package watch

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeWatcher accepts limit watches, then reports ErrLimit, and never delivers events.
type fakeWatcher struct {
	mu     sync.Mutex
	limit  int
	added  int
	events chan string
}

func (f *fakeWatcher) Add(string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.added >= f.limit {
		return ErrLimit
	}
	f.added++
	return nil
}
func (f *fakeWatcher) Events() <-chan string { return f.events }
func (f *fakeWatcher) Close() error          { return nil }

// shortDir keeps the socket path under macOS's ~104-byte limit, which t.TempDir() (test name in the path) exceeds.
func shortDir(t *testing.T) string {
	t.Helper()
	dir, err := os.MkdirTemp("", "hpt")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	return dir
}

func startDaemon(t *testing.T, h hooks, root string) *Daemon {
	t.Helper()
	t.Setenv("HPT_DATA_DIR", shortDir(t))
	d := &Daemon{Roots: []string{root}, Excludes: map[string]bool{}, CachePath: filepath.Join(t.TempDir(), "index.hpt"), hooks: h}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan error, 1)
	go func() { done <- d.Run(ctx) }()
	t.Cleanup(func() { cancel(); <-done })
	waitFor(t, "daemon start", func() bool { return len(d.handle("ping", "")) == 1 })
	return d
}

func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	for deadline := time.Now().Add(3 * time.Second); time.Now().Before(deadline); time.Sleep(10 * time.Millisecond) {
		if cond() {
			return
		}
	}
	t.Fatalf("timed out waiting for %s", what)
}

func queryHas(d *Daemon, name string) bool {
	return len(d.handle("query", QueryArg(10, false, name))) > 0
}

func TestFallsBackToPeriodicRescanWhenWatchLimitIsHit(t *testing.T) {
	root := t.TempDir()
	for _, n := range []string{"a", "b", "c", "d"} {
		os.Mkdir(filepath.Join(root, n), 0o755)
	}
	fake := &fakeWatcher{limit: 2, events: make(chan string)}
	d := startDaemon(t, hooks{
		NewWatcher:     func([]string, map[string]bool) (Watcher, error) { return fake, nil },
		TickEvery:      20 * time.Millisecond,
		DegradedRescan: 60 * time.Millisecond,
	}, root)

	waitFor(t, "degraded flag", d.isDegraded)
	if status := strings.Join(d.handle("status", ""), " "); !strings.Contains(status, "degraded true") {
		t.Fatalf("status = %q", status)
	}
	os.Mkdir(filepath.Join(root, "unwatched-new"), 0o755) // no event will ever arrive for this
	waitFor(t, "periodic rescan to find the new folder", func() bool { return queryHas(d, "unwatched-new") })
}

func TestCatchUpScanAfterSleep(t *testing.T) {
	root := t.TempDir()
	var mu sync.Mutex
	offset := time.Duration(0)
	clock := func() time.Time { mu.Lock(); defer mu.Unlock(); return time.Now().Add(offset) }
	d := startDaemon(t, hooks{
		NewWatcher: func([]string, map[string]bool) (Watcher, error) {
			return &fakeWatcher{limit: 1 << 20, events: make(chan string)}, nil
		},
		Clock:     clock,
		TickEvery: 20 * time.Millisecond,
	}, root)

	time.Sleep(200 * time.Millisecond) // let the start-up catch-up scan finish first
	os.Mkdir(filepath.Join(root, "made-while-asleep"), 0o755)
	time.Sleep(100 * time.Millisecond)
	if queryHas(d, "made-while-asleep") {
		t.Fatal("folder should not be known before the wake-up")
	}
	mu.Lock()
	offset = time.Hour // the wall clock jumps, as it does after the machine sleeps
	mu.Unlock()
	waitFor(t, "catch-up scan after wake", func() bool { return queryHas(d, "made-while-asleep") })
}

func TestOverflowTriggersFullRescan(t *testing.T) {
	root := t.TempDir()
	events := make(chan string)
	d := startDaemon(t, hooks{NewWatcher: func([]string, map[string]bool) (Watcher, error) {
		return &fakeWatcher{limit: 1 << 20, events: events}, nil
	}}, root)
	os.Mkdir(filepath.Join(root, "missed"), 0o755)
	events <- Overflow
	waitFor(t, "rescan after overflow", func() bool { return queryHas(d, "missed") })
}
