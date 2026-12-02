package app

import (
	"fmt"
	"reflect"
	"strings"
	"testing"

	"github.com/debarjunthakur/hpt/internal/launch"
	"github.com/debarjunthakur/hpt/internal/state"
)

// opening records what would get tabs; the last `left` jobs cannot be opened.
func opening(f *fixture, left int) *[]launch.Job {
	got := new([]launch.Job)
	f.Open = func(jobs []launch.Job) []launch.Job {
		*got = append(*got, jobs...)
		return jobs[len(jobs)-min(left, len(jobs)):]
	}
	return got
}

func jobs(list []launch.Job) (out []string) {
	for _, j := range list {
		out = append(out, j.Dir+": "+strings.Join(j.Argv, " "))
	}
	return
}

func TestSeveralFoldersGetATabEach(t *testing.T) {
	f := newFixture(t)
	opened := opening(f, 0)
	f.answers("2\nn\n")
	f.check([]string{"claude", "alpha", "gamma", "./later"}, 0, "")
	want := []string{f.path("work", "alpha") + ": claude", f.path("other", "gamma") + ": claude", f.path("plain", "later") + ": claude"}
	if !reflect.DeepEqual(jobs(*opened), want) {
		t.Errorf("opened %q", jobs(*opened))
	}
	if len(f.runs) != 0 || strings.Contains(f.errText.String(), "Do you want") {
		t.Errorf("the current shell stays out of it: ran %v", f.runs)
	}
	if n := len(state.Recents(f.Recent)); n != 3 {
		t.Errorf("%d folders recorded", n)
	}
}

func TestSeveralOpensNothingUnlessAllResolve(t *testing.T) {
	f := newFixture(t)
	opened := opening(f, 0)
	f.check([]string{"claude", "alpha", "nothing"}, 1, "")
	f.says("no folder named 'nothing'")
	f.answers("\n") // cancel the choice
	f.check([]string{"claude", "alpha", "gamma"}, 1, "")
	f.check([]string{"--cd", "claude", "alpha", "./later"}, 1, "")
	f.says("--cd")
	if len(*opened) != 0 || len(f.runs) != 0 || len(state.Recents(f.Recent)) != 0 {
		t.Errorf("opened %v, ran %v", *opened, f.runs)
	}
}

func TestEditorsRunOncePerFolder(t *testing.T) {
	f := newFixture(t)
	opened := opening(f, 0)
	f.check([]string{"code", "alpha", "./later"}, 0, "")
	want := []ran{{f.path("work", "alpha"), []string{"code", "."}}, {f.path("plain", "later"), []string{"code", "."}}}
	if !reflect.DeepEqual(f.runs, want) || len(*opened) != 0 {
		t.Errorf("ran %v, tabs %v", f.runs, *opened)
	}
}

func TestOneAfterAnotherWhenNothingCanOpenTabs(t *testing.T) {
	f := newFixture(t)
	opening(f, 3)
	f.answers("\nq\n")
	f.check([]string{"claude", "alpha", "./later", "."}, 0, "")
	f.says("Next (2/3): claude in " + f.path("plain", "later"))
	f.says("Enter to open, q to stop")
	if len(f.runs) != 2 {
		t.Errorf("q stops before the third: %v", f.runs)
	}
	f.Interactive, f.runs, f.exit = false, nil, 5
	f.check([]string{"claude", "alpha", "./later"}, 5, "")
	if len(f.runs) != 2 {
		t.Errorf("a script runs them all: %v", f.runs)
	}
}

func TestResumeSeveral(t *testing.T) {
	f := newFixture(t)
	opened := opening(f, 0)
	alpha, later := f.path("work", "alpha"), f.path("plain", "later")
	f.check([]string{"claude", "alpha"}, 0, "")
	f.check([]string{"codex", "./later"}, 0, "")
	f.check([]string{"resume", "alpha", "./later"}, 0, "")
	want := []string{alpha + ": claude --continue", later + ": codex resume --last"}
	if !reflect.DeepEqual(jobs(*opened), want) {
		t.Fatalf("opened %q", jobs(*opened))
	}
	if h := (*opened)[1].Hint; h != fmt.Sprintf("hpt codex %s", "./later") {
		t.Errorf("hint %q", h)
	}
	*opened = nil
	f.check([]string{"resume", "alpha", "."}, 1, "") // "." has no record and a script cannot be asked
	if len(*opened) != 0 {
		t.Errorf("opened %v", *opened)
	}
}
