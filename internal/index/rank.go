package index

import (
	"cmp"
	"slices"
	"strings"
)

// Match tiers, best first.
const (
	tierExact = iota
	tierPrefix
	tierSubstring
	tierFuzzy
	tierCount
)

// Query returns matching folder paths, best first. Tiers: exact leaf name, prefix,
// substring, fuzzy subsequence. Unless all is set, only the best non-empty tier is
// returned. A query containing a slash must match the end of the path.
func (ix *Index) Query(q string, limit int, all bool) []string {
	parent, leaf := splitQuery(q)
	if leaf == "" {
		return nil
	}
	var out []string
	for tier := 0; tier < tierCount; tier++ {
		hits := ix.tierMatches(tier, strings.ToLower(leaf), parent)
		sortHits(hits, tier, leaf)
		for _, h := range hits {
			out = append(out, h.path)
		}
		if len(out) > 0 && !all {
			break
		}
	}
	if limit > 0 && len(out) > limit {
		out = out[:limit]
	}
	return out
}

// splitQuery normalises separators and splits "a/b/leaf" into ("a/b", "leaf").
func splitQuery(q string) (parent, leaf string) {
	q = strings.NewReplacer("/", sep, `\`, sep).Replace(strings.TrimSpace(q))
	q = strings.Trim(q, sep)
	if i := strings.LastIndex(q, sep); i >= 0 {
		return strings.ToLower(q[:i]), q[i+1:]
	}
	return "", q
}

type hit struct {
	path  string
	name  string
	score int // lower is better; only fuzzy uses it
	depth int // number of separators in the path
}

func (ix *Index) tierMatches(tier int, leaf, parent string) []hit {
	var hits []hit
	add := func(e Entry, score int) {
		if parentMatches(e.Path, parent) {
			hits = append(hits, hit{path: e.Path, name: e.Name, score: score, depth: strings.Count(e.Path, sep)})
		}
	}
	switch tier {
	case tierExact, tierPrefix:
		lo, hi := ix.prefixRange(leaf)
		for _, e := range ix.Entries[lo:hi] {
			if (e.Name == leaf) == (tier == tierExact) {
				add(e, 0)
			}
		}
	case tierSubstring:
		for _, e := range ix.Entries {
			if !strings.HasPrefix(e.Name, leaf) && strings.Contains(e.Name, leaf) {
				add(e, 0)
			}
		}
	case tierFuzzy:
		for _, e := range ix.Entries {
			if span, ok := subsequenceSpan(e.Name, leaf); ok && !strings.Contains(e.Name, leaf) {
				add(e, span)
			}
		}
	}
	return hits
}

func parentMatches(path, parent string) bool {
	if parent == "" {
		return true
	}
	dir := strings.ToLower(path[:len(path)-len(Leaf(path))])
	dir = strings.TrimSuffix(dir, sep)
	return dir == parent || strings.HasSuffix(dir, sep+parent)
}

// subsequenceSpan reports whether q is a subsequence of name and, if so, the
// length of the tightest window containing it (smaller is better).
func subsequenceSpan(name, q string) (int, bool) {
	end, qi := -1, 0
	for i := 0; i < len(name) && qi < len(q); i++ {
		if name[i] == q[qi] {
			qi++
			end = i
		}
	}
	if qi < len(q) {
		return 0, false
	}
	start := end
	for qi = len(q) - 1; ; start-- { // walk back to shrink the window
		if name[start] == q[qi] {
			if qi == 0 {
				return end - start, true
			}
			qi--
		}
	}
}

func sortHits(hits []hit, tier int, leaf string) {
	slices.SortFunc(hits, func(a, b hit) int {
		if tier == tierExact { // a folder spelled exactly like the query beats a case variant
			if ca, cb := Leaf(a.path) == leaf, Leaf(b.path) == leaf; ca != cb {
				if ca {
					return -1
				}
				return 1
			}
		}
		return cmp.Or(
			cmp.Compare(a.score, b.score),
			cmp.Compare(a.depth, b.depth),
			cmp.Compare(len(a.name), len(b.name)),
			cmp.Compare(a.path, b.path),
		)
	})
}
