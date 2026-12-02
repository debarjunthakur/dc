package test

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/debarjunthakur/hpt/internal/ipc"
	"github.com/debarjunthakur/hpt/internal/watch"
)

var excludes = map[string]bool{"node_modules": true, ".git": true}

// sandbox is a fixture tree plus an isolated data dir, with the watcher running.
type sandbox struct {
	t    *testing.T
	root string
	stop context.CancelFunc
	done chan error
}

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

func newSandbox(t *testing.T) *sandbox {
	t.Helper()
	root := t.TempDir()
	t.Setenv("HPT_DATA_DIR", shortDir(t))
	for _, d := range []string{"work/alpha/src", "work/beta", "home/projects/gamma", "node_modules/pkg"} {
		os.MkdirAll(filepath.Join(root, d), 0o755)
	}
	s := &sandbox{t: t, root: root, done: make(chan error, 1)}
	ctx, cancel := context.WithCancel(context.Background())
	s.stop = cancel
	d := &watch.Daemon{Roots: []string{root}, Excludes: excludes, CachePath: filepath.Join(os.Getenv("HPT_DATA_DIR"), "index.hpt"), Logf: t.Logf}
	go func() { s.done <- d.Run(ctx) }()
	deadline := time.Now().Add(5 * time.Second)
	for !ipc.Running() {
		if time.Now().After(deadline) {
			t.Fatal("watcher did not start")
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Cleanup(func() { s.stop(); <-s.done })
	return s
}

func (s *sandbox) query(name string) []string {
	lines, err := ipc.Request("query", watch.QueryArg(50, false, name))
	if err != nil {
		s.t.Fatal(err)
	}
	return lines
}

// eventually waits up to a second, the acceptance limit for the index to catch up.
func (s *sandbox) eventually(what string, cond func() bool) time.Duration {
	s.t.Helper()
	start := time.Now()
	for time.Since(start) < time.Second {
		if cond() {
			return time.Since(start)
		}
		time.Sleep(10 * time.Millisecond)
	}
	s.t.Fatalf("not within 1s: %s", what)
	return 0
}

func (s *sandbox) path(parts ...string) string {
	return filepath.Join(append([]string{s.root}, parts...)...)
}

func TestWatcherServesInitialIndex(t *testing.T) {
	s := newSandbox(t)
	if got := s.query("alpha"); len(got) != 1 || got[0] != s.path("work", "alpha") {
		t.Fatalf("alpha = %v", got)
	}
	if got := s.query("pkg"); len(got) != 0 {
		t.Fatalf("excluded folder indexed: %v", got)
	}
}

func TestNewFolderFoundWithinOneSecond(t *testing.T) {
	s := newSandbox(t)
	os.MkdirAll(s.path("work", "fresh-project"), 0o755)
	took := s.eventually("new folder", func() bool { return len(s.query("fresh-project")) == 1 })
	t.Logf("new folder found after %s", took.Round(time.Millisecond))
}

func TestNewSubtreeAlreadyPopulatedIsIndexed(t *testing.T) {
	s := newSandbox(t)
	os.MkdirAll(s.path("work", "big", "a", "b", "deepest"), 0o755) // appears all at once
	s.eventually("deep folder", func() bool { return len(s.query("deepest")) == 1 })
	s.eventually("middle folder", func() bool { return len(s.query("b")) >= 1 })
}

func TestDeletedFolderDisappears(t *testing.T) {
	s := newSandbox(t)
	os.RemoveAll(s.path("work", "alpha"))
	s.eventually("alpha gone", func() bool { return len(s.query("alpha")) == 0 })
	s.eventually("subfolder gone", func() bool { return len(s.query("src")) == 0 })
}

func TestRenamedFolderMoves(t *testing.T) {
	s := newSandbox(t)
	if err := os.Rename(s.path("work", "beta"), s.path("work", "beta-renamed")); err != nil {
		t.Skip("rename not possible here:", err)
	}
	s.eventually("new name", func() bool { return len(s.query("beta-renamed")) == 1 })
	s.eventually("old name gone", func() bool { // "beta" now only prefix-matches beta-renamed
		got := s.query("beta")
		return len(got) == 1 && got[0] == s.path("work", "beta-renamed")
	})
}

func TestExcludedAndFilesAreIgnored(t *testing.T) {
	s := newSandbox(t)
	os.MkdirAll(s.path("work", "node_modules", "inner"), 0o755)
	os.WriteFile(s.path("work", "notes.txt"), []byte("x"), 0o644)
	os.MkdirAll(s.path("work", "marker"), 0o755)
	s.eventually("marker", func() bool { return len(s.query("marker")) == 1 })
	if got := s.query("inner"); len(got) != 0 {
		t.Fatalf("folder inside node_modules indexed: %v", got)
	}
	if got := s.query("notes"); len(got) != 0 {
		t.Fatalf("file indexed: %v", got)
	}
}

func TestCachePersistsAfterStop(t *testing.T) {
	s := newSandbox(t)
	os.MkdirAll(s.path("work", "persisted"), 0o755)
	s.eventually("persisted", func() bool { return len(s.query("persisted")) == 1 })
	s.stop()
	<-s.done
	s.done <- nil // keep Cleanup from blocking
	data, err := os.ReadFile(filepath.Join(os.Getenv("HPT_DATA_DIR"), "index.hpt"))
	if err != nil || !strings.Contains(string(data), "persisted") {
		t.Fatalf("cache missing the new folder: %v", err)
	}
}

// buildHelper compiles hpt-helper once for the CLI tests.
func buildHelper(t *testing.T) string {
	t.Helper()
	exe := filepath.Join(t.TempDir(), "hpt-helper")
	if runtime.GOOS == "windows" {
		exe += ".exe"
	}
	out, err := exec.Command("go", "build", "-o", exe, "../cmd/hpt-helper").CombinedOutput()
	if err != nil {
		t.Fatalf("build: %v\n%s", err, out)
	}
	return exe
}

func TestCLIWithoutWatcherReadsCache(t *testing.T) {
	exe := buildHelper(t)
	root := t.TempDir()
	os.MkdirAll(filepath.Join(root, "one", "wanted"), 0o755)
	env := append(os.Environ(), "HPT_DATA_DIR="+t.TempDir(), "HPT_ROOTS="+root)
	run := func(args ...string) (string, error) {
		cmd := exec.Command(exe, args...)
		cmd.Env = env
		out, err := cmd.Output()
		return strings.TrimSpace(string(out)), err
	}
	if out, err := run("scan"); err != nil || !strings.Contains(out, "indexed 3 folders") {
		t.Fatalf("scan: %q %v", out, err)
	}
	if out, _ := run("query", "wanted"); out != filepath.Join(root, "one", "wanted") {
		t.Fatalf("query = %q", out)
	}
	if out, _ := run("complete", "wan"); out != "wanted\t"+filepath.Join(root, "one", "wanted") {
		t.Fatalf("complete = %q", out)
	}
	if _, err := run("query", "nothing-here"); err == nil {
		t.Fatal("query with no match should exit non-zero")
	}
	os.MkdirAll(filepath.Join(root, "two"), 0o755)
	if out, _ := run("query", "two"); out != "" {
		t.Fatalf("new folder must not appear before the next scan, got %q", out)
	}
	run("scan")
	if out, _ := run("query", "two"); out != filepath.Join(root, "two") {
		t.Fatalf("after scan: %q", out)
	}
}

func TestCLIIgnore(t *testing.T) {
	exe := buildHelper(t)
	root, settings := t.TempDir(), t.TempDir()
	for _, d := range []string{"AppData/Local/inside", "work/appdata", "work/appdata-notes", "My Stuff/deep"} {
		os.MkdirAll(filepath.Join(root, d), 0o755)
	}
	file := filepath.Join(settings, "exclude")
	os.WriteFile(file, []byte("# mine\nbackups"), 0o644) // no trailing newline
	env := append(os.Environ(), "HPT_DATA_DIR="+shortDir(t), "HPT_CONFIG_DIR="+settings, "HPT_ROOTS="+root)
	run := func(args ...string) (string, error) {
		cmd := exec.Command(exe, args...)
		cmd.Env = env
		out, err := cmd.Output()
		return strings.TrimSpace(string(out)), err
	}
	run("scan")
	for _, bad := range [][]string{{}, {""}, {".."}, {"work/appdata"}, {`a\b`}, {"#x"}, {"a #b"}, {" a"}, {"ok", "bad/one"}} {
		if _, err := run(append([]string{"ignore"}, bad...)...); err == nil {
			t.Errorf("ignore %q should fail", bad)
		}
	}
	if out, err := run("ignore", "APPDATA", "my stuff"); err != nil || !strings.Contains(out, "removed 6 folders") {
		t.Fatalf("ignore: %q %v", out, err)
	}
	for _, gone := range []string{"appdata", "inside", "deep", "My Stuff"} {
		if out, _ := run("query", gone); strings.HasSuffix(strings.ToLower(out), strings.ToLower(gone)) {
			t.Errorf("%s still indexed: %q", gone, out)
		}
	}
	if out, _ := run("query", "appdata-notes"); out != filepath.Join(root, "work", "appdata-notes") {
		t.Errorf("a longer name must stay: %q", out)
	}
	run("ignore", "appdata") // again: no duplicate line
	run("scan")
	if out, _ := run("query", "inside"); out != "" {
		t.Errorf("rescan indexed an ignored folder: %q", out)
	}
	if b, _ := os.ReadFile(file); string(b) != "# mine\nbackups\nAPPDATA\nmy stuff\n" {
		t.Errorf("exclude file = %q", b)
	}
}
