// Command bench builds a large folder tree and measures scan, cache load and lookup times.
//
//	go run ./test/bench -n 1000000
//
// It only creates and deletes folders under a fresh temp directory (or -dir).
package main

import (
	"flag"
	"fmt"
	"math/rand"
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"time"

	"github.com/debarjunthakur/hpt/internal/index"
)

var words = []string{"src", "app", "lib", "docs", "api", "web", "core", "utils", "test", "build", "assets", "models",
	"views", "client", "server", "proto", "scripts", "config", "data", "common", "project", "service", "worker", "ui"}

func main() {
	n := flag.Int("n", 1_000_000, "approximate number of folders")
	dir := flag.String("dir", "", "parent directory (default: a new temp dir)")
	keep := flag.Bool("keep", false, "keep the tree afterwards")
	flag.Parse()

	root, err := os.MkdirTemp(*dir, "hpt-bench-")
	check(err)
	if !*keep {
		defer os.RemoveAll(root)
	}
	start := time.Now()
	made := build(root, *n)
	fmt.Printf("created %d folders in %s (%s)\n", made, time.Since(start).Round(time.Millisecond), root)

	runtime.GC()
	start = time.Now()
	ix := index.Scan([]string{root}, map[string]bool{"node_modules": true, ".git": true})
	scan := time.Since(start)
	fmt.Printf("scan:           %d folders in %s\n", len(ix.Entries), scan.Round(time.Millisecond))

	cache := filepath.Join(root, "..", filepath.Base(root)+".hpt")
	defer os.Remove(cache)
	start = time.Now()
	check(ix.Save(cache))
	fmt.Printf("save cache:     %s\n", time.Since(start).Round(time.Millisecond))
	start = time.Now()
	loaded, err := index.Load(cache)
	check(err)
	fmt.Printf("load cache:     %s (%d entries)\n", time.Since(start).Round(time.Millisecond), len(loaded.Entries))

	probe := ix.Entries[len(ix.Entries)/2]
	name := index.Leaf(probe.Path)
	timeIt("complete prefix", func() { loaded.Complete(name[:3], 200) })
	timeIt("query exact", func() { loaded.Query(name, 50, false) })
	timeIt("query prefix", func() { loaded.Query(name[:len(name)-1], 50, false) })
	timeIt("query substring", func() { loaded.Query(name[1:], 50, false) })
	timeIt("query fuzzy", func() { loaded.Query("zqx", 50, false) })
	timeIt("query all tiers", func() { loaded.Query("srv", 50, true) })
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	fmt.Printf("heap in use:    %d MiB\n", m.HeapAlloc>>20)
}

// timeIt reports the best and the median of 20 runs.
func timeIt(label string, f func()) {
	var runs []time.Duration
	for i := 0; i < 20; i++ {
		s := time.Now()
		f()
		runs = append(runs, time.Since(s))
	}
	best, median := runs[0], runs[0]
	for _, r := range runs {
		best = min(best, r)
	}
	sorted := append([]time.Duration{}, runs...)
	for i := range sorted {
		for j := i + 1; j < len(sorted); j++ {
			if sorted[j] < sorted[i] {
				sorted[i], sorted[j] = sorted[j], sorted[i]
			}
		}
	}
	median = sorted[len(sorted)/2]
	fmt.Printf("%-16s best %-10s median %s\n", label+":", best, median)
}

// build creates about n folders breadth-first with a fan-out of 12.
func build(root string, n int) int {
	var count int64
	var mu sync.Mutex
	level := []string{root}
	rng := rand.New(rand.NewSource(1))
	for count < int64(n) {
		var next []string
		var wg sync.WaitGroup
		jobs := make(chan string, 256)
		for w := 0; w < runtime.NumCPU()*2; w++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				for p := range jobs {
					if os.Mkdir(p, 0o755) == nil {
						mu.Lock()
						next = append(next, p)
						count++
						mu.Unlock()
					}
				}
			}()
		}
		for _, parent := range level {
			for i := 0; i < 12 && int(count)+len(jobs) < n; i++ {
				jobs <- filepath.Join(parent, fmt.Sprintf("%s%d", words[rng.Intn(len(words))], rng.Intn(1000)+i*1000))
			}
		}
		close(jobs)
		wg.Wait()
		if len(next) == 0 {
			break
		}
		level = next
	}
	return int(count)
}

func check(err error) {
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
