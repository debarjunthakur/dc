// Package index scans folders, stores them in a sorted list, and looks them up.
package index

import (
	"os"
	"sort"
	"strings"
	"time"
)

// Entry is one indexed folder. Name is the lowercased leaf name (the sort key).
type Entry struct {
	Name string
	Path string
}

// Index is a list of folders sorted by (Name, Path).
type Index struct {
	Roots   []string
	Entries []Entry
	Updated time.Time
}

var sep = string(os.PathSeparator)

// Leaf returns the last path element.
func Leaf(path string) string {
	return path[strings.LastIndexByte(path, os.PathSeparator)+1:]
}

func newEntry(path string) Entry {
	return Entry{Name: strings.ToLower(Leaf(path)), Path: path}
}

func less(a, b Entry) bool {
	if a.Name != b.Name {
		return a.Name < b.Name
	}
	return a.Path < b.Path
}

func sortEntries(es []Entry) {
	sort.Slice(es, func(i, j int) bool { return less(es[i], es[j]) })
}

// New builds an index from folder paths, sorting and removing duplicates.
func New(roots, paths []string) *Index {
	es := make([]Entry, 0, len(paths))
	for _, p := range paths {
		if Leaf(p) != "" {
			es = append(es, newEntry(p))
		}
	}
	sortEntries(es)
	return &Index{Roots: roots, Entries: dedupe(es), Updated: time.Now()}
}

func dedupe(es []Entry) []Entry {
	out := es[:0]
	for i, e := range es {
		if i == 0 || e != es[i-1] {
			out = append(out, e)
		}
	}
	return out
}

// Replace drops every entry at or under the given subtrees, then inserts found.
// The watcher calls it with the changed paths and a fresh scan of whatever still exists.
func (ix *Index) Replace(subtrees, found []string) {
	kept := ix.Entries
	if len(subtrees) > 0 {
		kept = make([]Entry, 0, len(ix.Entries))
		for _, e := range ix.Entries {
			if !under(e.Path, subtrees) {
				kept = append(kept, e)
			}
		}
	}
	ix.Entries = merge(kept, New(nil, found).Entries)
	ix.Updated = time.Now()
}

func under(path string, subtrees []string) bool {
	for _, s := range subtrees {
		if path == s || (strings.HasPrefix(path, s) && strings.HasPrefix(path[len(s):], sep)) {
			return true
		}
	}
	return false
}

func merge(a, b []Entry) []Entry {
	out := make([]Entry, 0, len(a)+len(b))
	i, j := 0, 0
	for i < len(a) && j < len(b) {
		switch {
		case a[i] == b[j]:
			out = append(out, a[i])
			i++
			j++
		case less(a[i], b[j]):
			out = append(out, a[i])
			i++
		default:
			out = append(out, b[j])
			j++
		}
	}
	out = append(out, a[i:]...)
	return append(out, b[j:]...)
}

// Contains reports whether the exact path is indexed.
func (ix *Index) Contains(path string) bool {
	e := newEntry(path)
	i := sort.Search(len(ix.Entries), func(i int) bool { return !less(ix.Entries[i], e) })
	return i < len(ix.Entries) && ix.Entries[i] == e
}

// prefixRange returns [lo,hi) of entries whose Name starts with prefix.
func (ix *Index) prefixRange(prefix string) (int, int) {
	es := ix.Entries
	lo := sort.Search(len(es), func(i int) bool { return es[i].Name >= prefix })
	hi := lo + sort.Search(len(es)-lo, func(i int) bool {
		n := es[lo+i].Name
		return n > prefix && !strings.HasPrefix(n, prefix)
	})
	return lo, hi
}

// Complete returns up to limit folders whose leaf name starts with prefix (case-insensitive).
func (ix *Index) Complete(prefix string, limit int) []Entry {
	lo, hi := ix.prefixRange(strings.ToLower(prefix))
	if limit > 0 && hi-lo > limit {
		hi = lo + limit
	}
	return ix.Entries[lo:hi]
}

// Added returns the entries of cur that are not in prev. Both must be sorted.
func Added(prev, cur []Entry) []Entry {
	var out []Entry
	i := 0
	for _, e := range cur {
		for i < len(prev) && less(prev[i], e) {
			i++
		}
		if i == len(prev) || prev[i] != e {
			out = append(out, e)
		}
	}
	return out
}
