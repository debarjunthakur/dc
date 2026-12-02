package watch

import (
	"context"
	"fmt"
	"net"
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/debarjunthakur/hpt/internal/index"
	"github.com/debarjunthakur/hpt/internal/ipc"
)

const (
	debounceDelay  = 200 * time.Millisecond
	saveDelay      = 2 * time.Second
	tickEvery      = 5 * time.Second
	wakeGap        = 20 * time.Second // a gap this long between ticks means the machine slept
	degradedRescan = 2 * time.Minute
)

// Timing and platform hooks that tests replace; zero values mean the defaults above.
type hooks struct {
	NewWatcher     func(roots []string, excludes map[string]bool) (Watcher, error)
	Clock          func() time.Time
	TickEvery      time.Duration
	DegradedRescan time.Duration
}

// Daemon keeps the index current and answers lookups over IPC.
type Daemon struct {
	Roots     []string
	Excludes  map[string]bool
	CachePath string
	Logf      func(format string, args ...any)
	hooks

	mu       sync.RWMutex
	ix       *index.Index
	w        Watcher
	degraded bool
	dirty    bool
	rescanMu sync.Mutex
	stop     context.CancelFunc
}

// Run serves until ctx is cancelled.
func (d *Daemon) Run(ctx context.Context) error {
	ctx, d.stop = context.WithCancel(ctx)
	defer d.stop()
	if d.Logf == nil {
		d.Logf = func(string, ...any) {}
	}
	l, err := ipc.Listen()
	if err != nil {
		return err
	}
	defer l.Close()
	newWatcher := d.NewWatcher
	if newWatcher == nil {
		newWatcher = New
	}
	w, err := newWatcher(d.Roots, d.Excludes)
	if err != nil {
		return err
	}
	defer w.Close()
	d.w = w
	d.loadCache()
	go ipc.Serve(l, d.handle)
	d.Logf("watching %d folders under %s", d.size(), strings.Join(d.Roots, ", "))

	go d.catchUp(ctx) // the cache may be stale: rescan once, and watch what it finds
	batches := make(chan []string)
	go Debounce(w.Events(), debounceDelay, batches)
	return d.loop(ctx, batches, l)
}

func (d *Daemon) loadCache() {
	if ix, err := index.Load(d.CachePath); err == nil && ix.SameRoots(d.Roots) {
		d.ix = ix
		return
	}
	d.ix = index.Scan(d.Roots, d.Excludes)
	d.dirty = true
}

func (d *Daemon) loop(ctx context.Context, batches <-chan []string, l net.Listener) error {
	every, degradedEvery, clock := d.TickEvery, d.DegradedRescan, d.Clock
	if every == 0 {
		every = tickEvery
	}
	if degradedEvery == 0 {
		degradedEvery = degradedRescan
	}
	if clock == nil {
		clock = time.Now
	}
	tick := time.NewTicker(every)
	defer tick.Stop()
	save := time.NewTimer(saveDelay)
	last, lastDegraded := clock().Round(0), clock()
	for {
		select {
		case <-ctx.Done():
			d.save()
			return nil
		case b, ok := <-batches:
			if !ok {
				d.save()
				return nil
			}
			d.apply(b)
			save.Reset(saveDelay)
		case <-save.C:
			d.save()
			save.Reset(saveDelay)
		case <-tick.C:
			now := clock().Round(0) // Round(0) drops the monotonic reading, which stops during sleep
			if gap := now.Sub(last); gap > wakeGap {
				d.Logf("woke after %s: catch-up scan", gap.Round(time.Second))
				go d.rescan()
			} else if d.isDegraded() && now.Sub(lastDegraded) > degradedEvery {
				lastDegraded = now
				go d.rescan()
			}
			last = now
		}
	}
}

func (d *Daemon) catchUp(ctx context.Context) {
	start := time.Now()
	d.watchAll(d.entries()) // watch the cached folders first, then rescan to catch what changed while we were down
	d.Logf("watching the cached folders took %s", time.Since(start).Round(time.Millisecond))
	if ctx.Err() == nil {
		d.rescan()
		d.Logf("start-up rescan finished after %s", time.Since(start).Round(time.Millisecond))
	}
}

// rescan replaces the whole index with a fresh scan.
func (d *Daemon) rescan() {
	d.rescanMu.Lock()
	defer d.rescanMu.Unlock()
	fresh := index.Scan(d.Roots, d.Excludes)
	d.mu.Lock()
	old := d.ix.Entries
	d.ix = fresh
	d.dirty = true
	d.mu.Unlock()
	d.watchAll(index.Added(old, fresh.Entries)) // everything older is already watched
}

// apply handles one debounced batch of changed paths.
func (d *Daemon) apply(paths []string) {
	start := time.Now()
	defer func() {
		if took := time.Since(start); took > 250*time.Millisecond {
			d.Logf("slow change batch: %d paths took %s", len(paths), took.Round(time.Millisecond))
		}
	}()
	var subtrees, found []string
	for _, p := range prune(paths) {
		if p == Overflow {
			go d.rescan()
			continue
		}
		fi, err := os.Lstat(p)
		switch {
		case err == nil && fi.IsDir():
			d.watchOne(p) // watch before scanning so nothing created in between is missed
			subtrees = append(subtrees, p)
			found = append(found, index.Walk([]string{p}, d.Excludes)...)
		case err == nil: // a plain file or symlink: nothing to index
		case d.contains(p):
			subtrees = append(subtrees, p)
		}
	}
	if len(subtrees) == 0 {
		return
	}
	d.watchPaths(found)
	d.mu.Lock()
	d.ix.Replace(subtrees, found)
	d.dirty = true
	d.mu.Unlock()
}

// prune drops paths that lie under another path in the batch: scanning the parent covers them.
func prune(paths []string) []string {
	sort.Strings(paths)
	var out []string
	for _, p := range paths {
		if n := len(out); n > 0 && p != Overflow && strings.HasPrefix(p, out[n-1]+sep) {
			continue
		}
		out = append(out, p)
	}
	return out
}

var sep = string(os.PathSeparator)

// watchAll watches folders shallowest first, so the top of every root is covered
// within moments even when a huge tree takes many seconds to finish.
func (d *Daemon) watchAll(es []index.Entry) {
	for _, e := range byDepth(es) {
		if !d.watchOne(e.Path) {
			return
		}
	}
}

func byDepth(es []index.Entry) []index.Entry {
	var buckets [][]index.Entry
	for _, e := range es {
		depth := strings.Count(e.Path, sep)
		for len(buckets) <= depth {
			buckets = append(buckets, nil)
		}
		buckets[depth] = append(buckets[depth], e)
	}
	out := make([]index.Entry, 0, len(es))
	for _, b := range buckets {
		out = append(out, b...)
	}
	return out
}

func (d *Daemon) watchPaths(paths []string) {
	for _, p := range paths {
		if !d.watchOne(p) {
			return
		}
	}
}

// watchOne adds a watch; it returns false once the OS limit is hit.
func (d *Daemon) watchOne(path string) bool {
	err := d.w.Add(path)
	if err == nil {
		return true
	}
	if err == ErrLimit {
		d.mu.Lock()
		first := !d.degraded
		d.degraded = true
		d.mu.Unlock()
		if first {
			d.Logf("%s", LimitHint())
		}
		return false
	}
	d.Logf("watch %s: %v", path, err)
	return true
}

func (d *Daemon) save() {
	d.mu.Lock()
	if !d.dirty {
		d.mu.Unlock()
		return
	}
	d.dirty = false
	snapshot := &index.Index{Roots: d.ix.Roots, Entries: d.ix.Entries, Updated: d.ix.Updated}
	d.mu.Unlock()
	if err := snapshot.Save(d.CachePath); err != nil {
		d.Logf("saving index: %v", err)
	}
}

func (d *Daemon) size() int              { d.mu.RLock(); defer d.mu.RUnlock(); return len(d.ix.Entries) }
func (d *Daemon) entries() []index.Entry { d.mu.RLock(); defer d.mu.RUnlock(); return d.ix.Entries }
func (d *Daemon) isDegraded() bool       { d.mu.RLock(); defer d.mu.RUnlock(); return d.degraded }
func (d *Daemon) contains(p string) bool { d.mu.RLock(); defer d.mu.RUnlock(); return d.ix.Contains(p) }

// handle answers one IPC request. Replies are plain lines.
func (d *Daemon) handle(verb, arg string) []string {
	d.mu.RLock()
	defer d.mu.RUnlock()
	switch verb {
	case "ping":
		return []string{"pong"}
	case "query": // arg: limit TAB all TAB name
		limit, all, name := parseQueryArg(arg)
		return d.ix.Query(name, limit, all)
	case "complete": // arg: limit TAB prefix
		limit, _, prefix := parseQueryArg(arg)
		return FormatComplete(d.ix.Complete(prefix, limit))
	case "status":
		return []string{fmt.Sprintf("folders %d", len(d.ix.Entries)), fmt.Sprintf("degraded %t", d.degraded)}
	case "stop":
		d.stop()
		return []string{"ok"}
	case "rescan":
		go d.rescan()
		return []string{"ok"}
	}
	return []string{"error unknown verb " + verb}
}

// QueryArg encodes limit, all and the name for the query and complete verbs.
func QueryArg(limit int, all bool, name string) string {
	return fmt.Sprintf("%d\t%t\t%s", limit, all, name)
}

func parseQueryArg(arg string) (limit int, all bool, name string) {
	parts := strings.SplitN(arg, "\t", 3)
	if len(parts) != 3 {
		return 50, false, arg
	}
	limit, _ = strconv.Atoi(parts[0])
	return limit, parts[1] == "true", parts[2]
}

// FormatComplete renders completion entries as "name<TAB>path".
func FormatComplete(es []index.Entry) []string {
	out := make([]string, len(es))
	for i, e := range es {
		out[i] = index.Leaf(e.Path) + "\t" + e.Path
	}
	return out
}
