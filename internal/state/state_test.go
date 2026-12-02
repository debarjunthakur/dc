package state

import (
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"
)

func TestDefaults(t *testing.T) {
	file := filepath.Join(t.TempDir(), "new dir", "defaults")
	if _, ok := Default(file, "code", "api"); ok {
		t.Fatal("nothing saved yet")
	}
	path := filepath.Join("home", "my projects", "Äpi;&%\t x")
	for _, err := range []error{SetDefault(file, "code", "API", path), SetDefault(file, "claude", "api", "other")} {
		if err != nil {
			t.Fatal(err)
		}
	}
	if got, ok := Default(file, "code", "Api"); !ok || got != path {
		t.Errorf("names are matched without case: %q %t", got, ok)
	}
	if err := SetDefault(file, "code", "api", "new"); err != nil {
		t.Fatal(err)
	}
	if got, _ := Default(file, "code", "api"); got != "new" {
		t.Errorf("replaced: %q", got)
	}
	if err := Forget(file, "code", "API"); err != nil {
		t.Fatal(err)
	}
	if _, ok := Default(file, "code", "api"); ok {
		t.Error("forgotten")
	}
	if got, _ := Default(file, "claude", "api"); got != "other" {
		t.Errorf("each command has its own: %q", got)
	}
}

func TestRecent(t *testing.T) {
	file := filepath.Join(t.TempDir(), "recent")
	at := func(n int) time.Time { return time.Unix(int64(1000+n), 0) }
	Record(file, "/a b", "claude", at(1))
	Record(file, "/ü", "codex", at(2))
	Record(file, "/a b", "opencode", at(3))
	got := Recents(file)
	want := []Visit{{"/a b", "opencode", at(3)}, {"/ü", "codex", at(2)}}
	if fmt.Sprint(got) != fmt.Sprint(want) {
		t.Errorf("one entry per folder, newest first: %v", got)
	}
	for i := range maxRecent + 20 {
		Record(file, fmt.Sprintf("/n%d", i), "claude", at(10+i))
	}
	if n := len(Recents(file)); n != maxRecent {
		t.Errorf("kept %d", n)
	}
}

// Two shells writing at once must not lose each other's entries.
func TestConcurrentWrites(t *testing.T) {
	dir := t.TempDir()
	defaults, recent := filepath.Join(dir, "defaults"), filepath.Join(dir, "recent")
	var wg sync.WaitGroup
	for i := range 40 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			name := fmt.Sprintf("p%d", i)
			if err := SetDefault(defaults, "code", name, "/"+name); err != nil {
				t.Error(err)
			}
			if err := Record(recent, "/"+name, "claude", time.Unix(int64(i), 0)); err != nil {
				t.Error(err)
			}
			Recents(recent) // readers while others write
		}()
	}
	wg.Wait()
	for i := range 40 {
		if got, ok := Default(defaults, "code", fmt.Sprintf("p%d", i)); !ok || got != fmt.Sprintf("/p%d", i) {
			t.Errorf("p%d lost: %q", i, got)
		}
	}
	if n := len(Recents(recent)); n != 40 {
		t.Errorf("%d of 40 folders recorded", n)
	}
	if left, _ := filepath.Glob(filepath.Join(dir, "*.*")); len(left) != 0 {
		t.Errorf("temporary files left behind: %v", left)
	}
}

// A lock left by a program that died must not block forever.
func TestStaleLock(t *testing.T) {
	file := filepath.Join(t.TempDir(), "defaults")
	os.WriteFile(file+".lock", nil, 0o600)
	old := time.Now().Add(-time.Minute)
	os.Chtimes(file+".lock", old, old)
	if err := SetDefault(file, "code", "a", "/a"); err != nil {
		t.Fatal(err)
	}
}
