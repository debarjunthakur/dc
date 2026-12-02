// Package watch reports folder create, rename and delete events under the index roots.
package watch

import (
	"errors"
	"strings"
	"time"

	"github.com/debarjunthakur/hpt/internal/index"
)

// Overflow is sent as an event path when the OS dropped events: do a full rescan.
const Overflow = ""

// ErrLimit means the OS refused more watches (inotify limit, open file limit).
var ErrLimit = errors.New("watch limit reached")

// Watcher is implemented once per platform.
type Watcher interface {
	// Add watches one folder. Backends that watch whole trees ignore it.
	Add(dir string) error
	// Events yields changed paths (or Overflow). Files are not filtered out here.
	Events() <-chan string
	Close() error
}

// Debounce groups paths from in into batches. A batch is flushed 'delay' after its
// first path, so latency stays bounded even under a constant stream of events.
func Debounce(in <-chan string, delay time.Duration, out chan<- []string) {
	defer close(out)
	for first := range in {
		batch := map[string]bool{first: true}
		timer := time.After(delay)
	collect:
		for {
			select {
			case p, ok := <-in:
				if !ok {
					break collect
				}
				batch[p] = true
			case <-timer:
				break collect
			}
		}
		paths := make([]string, 0, len(batch))
		for p := range batch {
			paths = append(paths, p)
		}
		out <- paths
	}
}

// Excluded reports whether any folder name below its root in path is excluded.
func Excluded(path string, roots []string, excludes map[string]bool) bool {
	for _, r := range roots {
		r = strings.TrimRight(r, `/\`) // a root such as D:\ or / already ends in a separator
		if rest, ok := strings.CutPrefix(path, r); ok && (rest == "" || rest[0] == '/' || rest[0] == '\\') {
			for _, name := range strings.FieldsFunc(rest, func(c rune) bool { return c == '/' || c == '\\' }) {
				if !index.Indexable(name, excludes) {
					return true
				}
			}
			return false
		}
	}
	return false
}
