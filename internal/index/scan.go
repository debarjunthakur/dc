package index

import (
	"os"
	"runtime"
	"strings"
	"sync"
)

// Scan walks the roots in parallel and returns a fresh index. Folders only.
func Scan(roots []string, excludes map[string]bool) *Index {
	return New(roots, Walk(roots, excludes))
}

// Walk returns the roots and every folder below them, skipping excluded names
// before descending and never following symlinks.
func Walk(roots []string, excludes map[string]bool) []string {
	w := &walker{excludes: excludes}
	w.cond = sync.NewCond(&w.mu)
	var all []string
	for _, r := range roots {
		if fi, err := os.Stat(r); err == nil && fi.IsDir() {
			all = append(all, r)
			w.stack = append(w.stack, r)
			w.pending++
		}
	}
	n := runtime.NumCPU() * 2
	results := make([][]string, n)
	var wg sync.WaitGroup
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func(i int) { defer wg.Done(); results[i] = w.work() }(i)
	}
	wg.Wait()
	for _, r := range results {
		all = append(all, r...)
	}
	return all
}

type walker struct {
	excludes map[string]bool
	mu       sync.Mutex
	cond     *sync.Cond
	stack    []string
	pending  int // folders queued or being read
}

func (w *walker) next() (string, bool) {
	w.mu.Lock()
	defer w.mu.Unlock()
	for len(w.stack) == 0 && w.pending > 0 {
		w.cond.Wait()
	}
	if len(w.stack) == 0 {
		return "", false
	}
	d := w.stack[len(w.stack)-1]
	w.stack = w.stack[:len(w.stack)-1]
	return d, true
}

func (w *walker) done(children []string) {
	w.mu.Lock()
	w.stack = append(w.stack, children...)
	w.pending += len(children) - 1
	w.mu.Unlock()
	w.cond.Broadcast()
}

func (w *walker) work() []string {
	var found []string
	for {
		dir, ok := w.next()
		if !ok {
			return found
		}
		children := w.subdirs(dir)
		found = append(found, children...)
		w.done(children)
	}
}

func (w *walker) subdirs(dir string) []string {
	f, err := os.Open(dir)
	if err != nil {
		return nil
	}
	defer f.Close()
	entries, _ := f.ReadDir(-1) // unsorted: sorting is wasted work here
	var out []string
	for _, e := range entries {
		if e.IsDir() && Indexable(e.Name(), w.excludes) {
			out = append(out, dir+sep+e.Name())
		}
	}
	return out
}

// Indexable reports whether a folder name may be indexed.
// Names with newlines are skipped because the cache file is line-based.
func Indexable(name string, excludes map[string]bool) bool {
	return !excludes[strings.ToLower(name)] && !strings.ContainsAny(name, "\n\r")
}
