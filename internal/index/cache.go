package index

import (
	"bufio"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Cache file format (text, UTF-8):
//
//	hpt-index 1
//	updated <unix seconds>
//	root <path>        (zero or more)
//	---
//	<folder path>      (one per line, in sorted order)
const magic = "hpt-index 1"

// Save writes the index atomically (temp file, then rename).
func (ix *Index) Save(path string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	tmp := path + ".tmp"
	f, err := os.Create(tmp)
	if err != nil {
		return err
	}
	w := bufio.NewWriterSize(f, 1<<20)
	fmt.Fprintf(w, "%s\nupdated %d\n", magic, ix.Updated.Unix())
	for _, r := range ix.Roots {
		fmt.Fprintf(w, "root %s\n", r)
	}
	w.WriteString("---\n")
	for _, e := range ix.Entries {
		w.WriteString(e.Path)
		w.WriteByte('\n')
	}
	if err := w.Flush(); err != nil {
		f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// Load reads a cache file. Path strings share one backing allocation.
func Load(path string) (*Index, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	s := string(b)
	ix := &Index{}
	if err := parseHeader(ix, &s); err != nil {
		return nil, err
	}
	ix.Entries = make([]Entry, 0, strings.Count(s, "\n"))
	for len(s) > 0 {
		line, rest, _ := strings.Cut(s, "\n")
		s = rest
		if line != "" {
			ix.Entries = append(ix.Entries, newEntry(line))
		}
	}
	if !sort.SliceIsSorted(ix.Entries, func(i, j int) bool { return less(ix.Entries[i], ix.Entries[j]) }) {
		sortEntries(ix.Entries)
	}
	return ix, nil
}

func parseHeader(ix *Index, s *string) error {
	first, rest, _ := strings.Cut(*s, "\n")
	if first != magic {
		return errors.New("not a hpt index file")
	}
	*s = rest
	for {
		line, rest, found := strings.Cut(*s, "\n")
		if !found {
			return errors.New("truncated hpt index file")
		}
		*s = rest
		switch {
		case line == "---":
			return nil
		case strings.HasPrefix(line, "updated "):
			n, _ := strconv.ParseInt(line[8:], 10, 64)
			ix.Updated = time.Unix(n, 0)
		case strings.HasPrefix(line, "root "):
			ix.Roots = append(ix.Roots, line[5:])
		}
	}
}

// SameRoots reports whether the index was built from exactly these roots.
func (ix *Index) SameRoots(roots []string) bool {
	if len(ix.Roots) != len(roots) {
		return false
	}
	for i := range roots {
		if ix.Roots[i] != roots[i] {
			return false
		}
	}
	return true
}

// Open loads the cache, or scans and saves when it is missing, unreadable,
// or was built from different roots.
func Open(cachePath string, roots []string, excludes map[string]bool) *Index {
	if ix, err := Load(cachePath); err == nil && ix.SameRoots(roots) {
		return ix
	}
	ix := Scan(roots, excludes)
	ix.Save(cachePath)
	return ix
}
