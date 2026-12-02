package watch

import (
	"path/filepath"
	"reflect"
	"testing"
	"time"

	"github.com/debarjunthakur/hpt/internal/index"
)

func TestDebounceBatchesAndDedupes(t *testing.T) {
	in, out := make(chan string), make(chan []string, 4)
	go Debounce(in, 50*time.Millisecond, out)
	in <- "a"
	in <- "b"
	in <- "a"
	batch := <-out
	if len(batch) != 2 {
		t.Fatalf("want 2 unique paths, got %v", batch)
	}
	in <- "c"
	if got := <-out; !reflect.DeepEqual(got, []string{"c"}) {
		t.Fatalf("second batch = %v", got)
	}
	close(in)
}

func TestDebounceLatencyIsBounded(t *testing.T) {
	in, out := make(chan string), make(chan []string, 1)
	go Debounce(in, 100*time.Millisecond, out)
	stop := make(chan bool)
	go func() { // a constant stream must not postpone the flush forever
		for {
			select {
			case in <- "x":
				time.Sleep(10 * time.Millisecond)
			case <-stop:
				return
			}
		}
	}()
	start := time.Now()
	<-out
	close(stop)
	if d := time.Since(start); d > 400*time.Millisecond {
		t.Fatalf("flush took %s", d)
	}
}

func TestExcluded(t *testing.T) {
	roots := []string{"/r", "/home/u"}
	ex := map[string]bool{"node_modules": true, ".git": true}
	cases := map[string]bool{
		"/r/app":                  false,
		"/r/app/node_modules":     true,
		"/r/app/node_modules/x/y": true,
		"/home/u/.git/hooks":      true,
		"/home/u/work":            false,
		"/r":                      false,
		"/rx/node_modules":        false, // not under any root
		"/r/NODE_MODULES/pkg":     true,
	}
	for path, want := range cases {
		if got := Excluded(path, roots, ex); got != want {
			t.Errorf("Excluded(%q) = %v, want %v", path, got, want)
		}
	}
}

func TestPruneDropsDescendants(t *testing.T) {
	j := filepath.Join
	got := prune([]string{j("/a", "b", "c"), j("/a"), j("/ab"), j("/a", "b")})
	if want := []string{j("/a"), j("/ab")}; !reflect.DeepEqual(got, want) {
		t.Fatalf("prune = %v, want %v", got, want)
	}
}

func TestByDepthPutsShallowFoldersFirst(t *testing.T) {
	j := filepath.Join
	es := []index.Entry{{Name: "c", Path: j("/r", "a", "b", "c")}, {Name: "a", Path: j("/r", "a")}, {Name: "b", Path: j("/r", "a", "b")}, {Name: "z", Path: j("/r", "z")}}
	var got []string
	for _, e := range byDepth(es) {
		got = append(got, e.Name)
	}
	if want := []string{"a", "z", "b", "c"}; !reflect.DeepEqual(got, want) {
		t.Fatalf("byDepth = %v, want %v", got, want)
	}
}

func TestExcludedUnderADriveOrFilesystemRoot(t *testing.T) {
	ex := map[string]bool{"appdata": true}
	for root, path := range map[string]string{`D:\`: `D:\x\AppData\y`, "/": "/x/AppData"} {
		if !Excluded(path, []string{root}, ex) {
			t.Errorf("%s under root %s should be excluded", path, root)
		}
	}
}
