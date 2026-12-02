package app

import (
	"fmt"
	"os"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/debarjunthakur/hpt/internal/state"
)

func (f *fixture) lastRun() string {
	if len(f.runs) == 0 {
		return ""
	}
	r := f.runs[len(f.runs)-1]
	return r.dir + ": " + strings.Join(r.argv, " ")
}

func TestAgentIsRecordedBeforeItStarts(t *testing.T) {
	f := newFixture(t)
	var seen []state.Visit
	f.Exec = func(string, []string) (int, error) { seen = state.Recents(f.Recent); return 1, nil }
	f.check([]string{"claude", "alpha"}, 1, "")
	if len(seen) != 1 || seen[0].Path != f.path("work", "alpha") || seen[0].Tool != "claude" {
		t.Fatalf("recorded at launch: %v", seen)
	}
	// code is not an agent: it must not replace claude
	f.check([]string{"code", "alpha"}, 1, "")
	if got := state.Recents(f.Recent); len(got) != 1 || got[0].Tool != "claude" {
		t.Errorf("after code: %v", got)
	}
}

func TestResumeTheLastAgentThere(t *testing.T) {
	f := newFixture(t)
	alpha := f.path("work", "alpha")
	f.check([]string{"codex", "alpha"}, 0, "")
	f.check([]string{"claude", "alpha"}, 0, "")
	f.check([]string{"resume", "alpha"}, 0, "")
	if got := f.lastRun(); got != alpha+": claude --continue" {
		t.Errorf("ran %q", got)
	}
	f.check([]string{"resume", "alpha", "--cd"}, 0, alpha)
	f.answers("y\n")
	f.check([]string{"resume", "alpha"}, 0, alpha)
}

func TestResumeWithoutARecordAsksWhichAgent(t *testing.T) {
	f := newFixture(t)
	f.check([]string{"resume", "alpha"}, 1, "")
	f.says("no agent recorded")
	f.says("hpt claude alpha")
	if len(f.runs) != 0 {
		t.Fatal("nothing should run")
	}
	f.answers("2\nn\n") // only installed agents are offered: claude, codex
	f.check([]string{"resume", "alpha"}, 0, "")
	f.says("1) claude")
	f.says("2) codex")
	if strings.Contains(f.errText.String(), "agy") {
		t.Error("agy is not installed")
	}
	if got := f.lastRun(); got != f.path("work", "alpha")+": codex resume --last" {
		t.Errorf("ran %q", got)
	}
	if v := state.Recents(f.Recent); len(v) != 1 || v[0].Tool != "codex" {
		t.Errorf("recorded %v", v)
	}
	f.Installed = func(string) bool { return false }
	f.answers("1\n")
	f.check([]string{"resume", "gamma"}, 1, "")
	f.says("no agent")
}

func TestResumeFailureIsNotRetried(t *testing.T) {
	f := newFixture(t)
	f.check([]string{"claude", "alpha"}, 0, "")
	f.runs, f.exit = nil, 2
	f.check([]string{"resume", "alpha"}, 2, "")
	f.says("To start fresh: hpt claude alpha")
	if len(f.runs) != 1 {
		t.Errorf("ran %v", f.runs)
	}
	f.exit = 130 // Ctrl-C is not a failure
	f.check([]string{"resume", "alpha"}, 130, "")
	if strings.Contains(f.errText.String(), "start fresh") {
		t.Error("no hint after Ctrl-C")
	}
}

func TestBareResumeListsRecentFolders(t *testing.T) {
	f := newFixture(t)
	f.check([]string{"resume"}, 1, "")
	f.says("no agent has been used yet")

	at := func(n int) time.Time { return time.Unix(int64(n), 0) }
	var made []string
	for i := range 25 {
		dir := f.path("many", fmt.Sprintf("p%02d", i))
		os.MkdirAll(dir, 0o755)
		state.Record(f.Recent, dir, "claude", at(i))
		made = append(made, dir)
	}
	state.Record(f.Recent, f.path("deleted"), "claude", at(99))
	state.Record(f.Recent, made[0], "codex", at(50))

	var offered []string
	f.Interactive = true
	f.In = strings.NewReader("n\n")
	f.Pick = func(_ string, items []string) (int, bool) { offered = items; return 1, true }
	f.check([]string{"resume"}, 0, "")
	want := []string{made[0] + "  (codex)", made[24] + "  (claude)"}
	if len(offered) != 20 || !reflect.DeepEqual(offered[:2], want) {
		t.Fatalf("%d offered: %v, want to start %v", len(offered), offered, want)
	}
	if got := f.lastRun(); got != made[24]+": claude --continue" {
		t.Errorf("ran %q", got)
	}
	f.Pick = func(string, []string) (int, bool) { return 0, false }
	f.runs = nil
	f.check([]string{"resume"}, 1, "")
	f.Interactive = false
	f.check([]string{"resume"}, 1, "")
	f.says(made[0])
	if len(f.runs) != 0 {
		t.Errorf("ran %v", f.runs)
	}
}

func TestResumeRemembersItsOwnChoice(t *testing.T) {
	f := newFixture(t)
	f.check([]string{"claude", "./later"}, 0, "")
	f.answers("2\ny\n1\nn\n") // folder, "every time?", agent, "open here?"
	f.check([]string{"resume", "gamma"}, 0, "")
	if got, _ := state.Default(f.Defaults, "resume", "gamma"); got != f.path("other", "gamma") {
		t.Errorf("remembered %q", got)
	}
}
