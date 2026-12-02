package index

import (
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"testing"
)

func p(parts ...string) string {
	return filepath.Join(append([]string{string(os.PathSeparator) + "r"}, parts...)...)
}

func fixture() *Index {
	return New([]string{p()}, []string{
		p("api"), p("work", "api"), p("api-gateway"), p("old", "legacy-api"),
		p("Project"), p("projects", "web"), p("a", "b", "web"), p("x", "y", "web"),
		p("zebra-crossing-app"),
	})
}

func TestRankingTiers(t *testing.T) {
	ix := fixture()
	cases := []struct {
		name  string
		query string
		want  []string
	}{
		{"exact beats prefix and substring, shallow first", "api", []string{p("api"), p("work", "api")}},
		{"exact is case-insensitive", "PROJECT", []string{p("Project")}},
		{"prefix when no exact", "api-g", []string{p("api-gateway")}},
		{"substring when no prefix", "gateway", []string{p("api-gateway")}},
		{"fuzzy subsequence", "zbra", []string{p("zebra-crossing-app")}},
		{"fuzzy needs order", "arz", nil},
		{"no match", "nothing", nil},
	}
	for _, c := range cases {
		if got := ix.Query(c.query, 50, false); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: Query(%q) = %v, want %v", c.name, c.query, got, c.want)
		}
	}
}

func TestQueryAllReturnsEveryTierInOrder(t *testing.T) {
	got := fixture().Query("api", 50, true)
	want := []string{p("api"), p("work", "api"), p("api-gateway"), p("old", "legacy-api")}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v want %v", got, want)
	}
}

func TestPathSuffixQuery(t *testing.T) {
	ix := fixture()
	got := ix.Query("b/web", 50, false)
	if want := []string{p("a", "b", "web")}; !reflect.DeepEqual(got, want) {
		t.Errorf("b/web = %v, want %v", got, want)
	}
	if got := ix.Query("y/web", 50, false); len(got) != 1 || got[0] != p("x", "y", "web") {
		t.Errorf("y/web = %v", got)
	}
	if got := ix.Query("nope/web", 50, false); len(got) != 0 {
		t.Errorf("nope/web = %v, want none", got)
	}
	if got := ix.Query(`a\b\web`, 50, false); len(got) != 1 {
		t.Errorf("backslash form = %v", got)
	}
}

func TestFuzzyPrefersTighterMatch(t *testing.T) {
	ix := New(nil, []string{p("a-b-c-d"), p("axbxxxxxc"), p("xaxxbxxc")})
	got := ix.Query("abc", 50, false)
	if len(got) != 3 || got[0] != p("a-b-c-d") {
		t.Fatalf("fuzzy order = %v", got)
	}
}

func TestComplete(t *testing.T) {
	got := fixture().Complete("api", 10)
	var names []string
	for _, e := range got {
		names = append(names, Leaf(e.Path))
	}
	sort.Strings(names)
	if want := []string{"api", "api", "api-gateway"}; !reflect.DeepEqual(names, want) {
		t.Fatalf("Complete(api) = %v, want %v", names, want)
	}
	if n := len(fixture().Complete("api", 2)); n != 2 {
		t.Fatalf("limit not applied: %d", n)
	}
	if n := len(fixture().Complete("", 0)); n != 9 {
		t.Fatalf("empty prefix should list all, got %d", n)
	}
}

func TestReplaceAddsAndRemovesSubtrees(t *testing.T) {
	ix := fixture()
	ix.Replace([]string{p("work")}, nil)
	if ix.Contains(p("work", "api")) {
		t.Error("subtree entry should be gone")
	}
	ix.Replace([]string{p("new")}, []string{p("new"), p("new", "deep")})
	if !ix.Contains(p("new", "deep")) || !ix.Contains(p("api")) {
		t.Error("added entries missing or old entries lost")
	}
	if got := ix.Query("deep", 5, false); len(got) != 1 {
		t.Errorf("new folder not queryable: %v", got)
	}
}

func TestReplaceDoesNotRemoveSiblingWithSharedPrefix(t *testing.T) {
	ix := New(nil, []string{p("app"), p("app-two")})
	ix.Replace([]string{p("app")}, nil)
	if !ix.Contains(p("app-two")) || ix.Contains(p("app")) {
		t.Fatal("prefix removal must respect path separators")
	}
}

func TestScanExclusionsAndSymlinks(t *testing.T) {
	root := t.TempDir()
	for _, d := range []string{"keep/sub", "node_modules/x", ".git/hooks", "a/dist/b", "a/target", "a/real", "Keep2"} {
		os.MkdirAll(filepath.Join(root, d), 0o755)
	}
	ex := map[string]bool{"node_modules": true, ".git": true, "dist": true, "target": true}
	ix := Scan([]string{root}, ex)
	var got []string
	for _, e := range ix.Entries {
		rel, _ := filepath.Rel(root, e.Path)
		got = append(got, filepath.ToSlash(rel))
	}
	sort.Strings(got)
	want := []string{".", "Keep2", "a", "a/real", "keep", "keep/sub"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("scanned %v, want %v", got, want)
	}
}

func TestCacheRoundTrip(t *testing.T) {
	ix := fixture()
	path := filepath.Join(t.TempDir(), "sub", "index.hpt")
	if err := ix.Save(path); err != nil {
		t.Fatal(err)
	}
	got, err := Load(path)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(got.Entries, ix.Entries) || !got.SameRoots(ix.Roots) {
		t.Fatal("round trip changed the index")
	}
	if got.Updated.Unix() != ix.Updated.Unix() {
		t.Fatal("timestamp lost")
	}
}

func TestCacheRejectsGarbageAndTruncation(t *testing.T) {
	dir := t.TempDir()
	for name, body := range map[string]string{"garbage": "hello\n", "truncated": "hpt-index 1\nupdated 1\nroot /r\n", "empty": ""} {
		f := filepath.Join(dir, name)
		os.WriteFile(f, []byte(body), 0o644)
		if _, err := Load(f); err == nil {
			t.Errorf("%s should fail to load", name)
		}
	}
	unsorted := filepath.Join(dir, "unsorted")
	os.WriteFile(unsorted, []byte("hpt-index 1\nupdated 1\n---\n"+p("b")+"\n"+p("a")+"\n"), 0o644)
	ix, err := Load(unsorted)
	if err != nil || ix.Entries[0].Name != "a" {
		t.Fatalf("unsorted cache should be re-sorted: %v %v", err, ix)
	}
}

func TestSkipsNamesWithNewlines(t *testing.T) {
	if Indexable("bad\nname", nil) || !Indexable("fine", nil) {
		t.Fatal("newline names must be skipped")
	}
}

func TestAddedFindsOnlyNewEntries(t *testing.T) {
	prev := New(nil, []string{p("a"), p("b"), p("x", "c")}).Entries
	cur := New(nil, []string{p("a"), p("b"), p("b2"), p("x", "c"), p("y", "a")}).Entries
	var got []string
	for _, e := range Added(prev, cur) {
		got = append(got, e.Path)
	}
	if want := []string{p("y", "a"), p("b2")}; !reflect.DeepEqual(got, want) {
		t.Fatalf("Added = %v, want %v", got, want)
	}
	if n := len(Added(cur, cur)); n != 0 {
		t.Fatalf("nothing is new, got %d", n)
	}
}
