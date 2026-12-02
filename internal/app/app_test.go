package app

import (
	"bytes"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/state"
)

type ran struct {
	dir  string
	argv []string
}

// fixture is an App over real temp folders, with fake lookup and launching.
type fixture struct {
	*App
	t       *testing.T
	root    string
	runs    []ran
	exit    int
	errText bytes.Buffer
	ignored []string
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	for _, d := range []string{"work/alpha", "home/gamma", "other/gamma", "plain/later"} {
		os.MkdirAll(filepath.Join(root, d), 0o755)
	}
	f := &fixture{t: t, root: root}
	defaults := filepath.Join(root, "defaults")
	found := map[string][]string{
		"alpha": {f.path("work", "alpha")},
		"gamma": {f.path("home", "gamma"), f.path("other", "gamma")},
	}
	f.App = &App{
		In: strings.NewReader(""), Err: &f.errText, Defaults: defaults,
		Lookup: func(name string) []string { return found[name] },
		Commands: func() ([]config.Command, error) {
			return []config.Command{
				{Name: "code", Run: "code ."},
				{Name: "claude", Run: "claude", Resume: "claude --continue"},
				{Name: "codex", Run: "codex", Resume: "codex resume --last"},
				{Name: "agy", Run: "agy", Resume: "agy --continue"},
			}, nil
		},
		Exec: func(dir string, argv []string) (int, error) {
			f.runs = append(f.runs, ran{dir, argv})
			return f.exit, nil
		},
		Ignore:    func(names []string) error { f.ignored = names; return nil },
		Installed: func(program string) bool { return program != "agy" },
		Recent:    filepath.Join(root, "recent"),
	}
	t.Chdir(f.path("plain"))
	return f
}

func (f *fixture) path(parts ...string) string {
	return filepath.Join(append([]string{f.root}, parts...)...)
}

// answers makes the fixture interactive with these lines typed.
func (f *fixture) answers(lines string) {
	f.Interactive = true
	f.In = strings.NewReader(lines)
}

func (f *fixture) check(args []string, wantCode int, wantCd string) {
	f.t.Helper()
	f.errText.Reset()
	cd, code := f.Run(args)
	if code != wantCode || cd != wantCd {
		f.t.Errorf("%v: code %d cd %q, want %d %q\n%s", args, code, cd, wantCode, wantCd, f.errText.String())
	}
}

func (f *fixture) says(want string) {
	f.t.Helper()
	if !strings.Contains(f.errText.String(), want) {
		f.t.Errorf("message %q does not contain %q", f.errText.String(), want)
	}
}

func TestGoToFolder(t *testing.T) {
	f := newFixture(t)
	f.check([]string{"alpha"}, 0, f.path("work", "alpha"))
	f.check([]string{"nothing"}, 1, "")
	f.says("hpt: no folder named 'nothing'")
	f.check([]string{"./later"}, 0, f.path("plain", "later"))
	f.check([]string{".."}, 0, f.root)
	f.check([]string{"./nope"}, 1, "")
	f.says("hpt: no such folder: ./nope")
}

func TestSeveralMatches(t *testing.T) {
	f := newFixture(t)
	f.check([]string{"gamma"}, 1, "")
	f.says("several folders match")
	f.says(f.path("other", "gamma"))
	f.answers("2\n")
	f.check([]string{"gamma"}, 0, f.path("other", "gamma"))
	for _, cancel := range []string{"\n", "9\n", ""} {
		f.answers(cancel)
		f.check([]string{"gamma"}, 1, "")
	}
}

func TestRunCommandInFolder(t *testing.T) {
	f := newFixture(t)
	f.exit = 3
	f.check([]string{"code", "alpha"}, 3, "")
	want := []ran{{f.path("work", "alpha"), []string{"code", "."}}}
	if !reflect.DeepEqual(f.runs, want) {
		t.Errorf("ran %v, want %v", f.runs, want)
	}
	if strings.Contains(f.errText.String(), "Do you want") {
		t.Error("a non-interactive run must not ask")
	}
}

func TestShellFollowsAfterCommand(t *testing.T) {
	f := newFixture(t)
	alpha := f.path("work", "alpha")
	f.check([]string{"--cd", "code", "alpha"}, 0, alpha)
	f.answers("y\n")
	f.check([]string{"code", "alpha"}, 0, alpha)
	f.says("Do you want that location opened in this shell session as well? [y/N] ")
	for _, no := range []string{"n\n", "\n", "no\n"} {
		f.answers(no)
		f.check([]string{"code", "alpha"}, 0, "")
	}
	f.answers("y\n")
	f.check([]string{"code", "alpha", "--no-cd"}, 0, "")
	f.answers("y\n")
	f.check([]string{"code", "."}, 0, "")
	if strings.Contains(f.errText.String(), "Do you want") {
		t.Error("no question when already in the folder")
	}
}

func TestPickThenQuestionReadTheSameInput(t *testing.T) {
	f := newFixture(t)
	f.answers("1\nn\ny\n") // the pick, "every time?", "open here too?"
	f.check([]string{"code", "gamma"}, 0, f.path("home", "gamma"))
}

func TestCommandErrors(t *testing.T) {
	f := newFixture(t)
	f.check([]string{"frobnicate", "alpha"}, 1, "")
	f.says("hpt: unknown command 'frobnicate'. Known commands: cd ignore code claude codex agy resume")
	f.check([]string{"code", "alpha", "gamma"}, 1, "")
	f.says("hpt: too many arguments")
	f.says("usage: hpt")
	if len(f.runs) != 0 {
		t.Errorf("nothing should run: %v", f.runs)
	}
}

func TestHelpAndIgnore(t *testing.T) {
	f := newFixture(t)
	f.check([]string{"--help"}, 0, "")
	f.says("usage: hpt")
	f.check([]string{"ignore", "a", "b"}, 0, "")
	if !reflect.DeepEqual(f.ignored, []string{"a", "b"}) {
		t.Errorf("ignored %v", f.ignored)
	}
}

func TestPathLike(t *testing.T) {
	for _, p := range []string{".", "..", "../..", "~", "~/x", `~\x`, "/x", `\x`, "a/b", `a\b`} {
		if !IsPath(p) {
			t.Errorf("%q should be a path", p)
		}
	}
	for _, n := range []string{"alpha", "my-project", "code", ".config", "~x"} {
		if IsPath(n) {
			t.Errorf("%q should be a name", n)
		}
	}
}

// pickAndRemember: choose the second gamma and answer the "every time?" question.
func TestRememberChoice(t *testing.T) {
	f := newFixture(t)
	home, other := f.path("home", "gamma"), f.path("other", "gamma")

	f.answers("2\ny\nn\n")
	f.check([]string{"code", "gamma"}, 0, "")
	f.says("Open this folder every time? [y/N] ")

	// used without asking, and said so, whatever the case of the name
	f.answers("n\n")
	f.check([]string{"code", "GAMMA"}, 0, "")
	f.says("hpt: opening " + other + " (remembered; to choose again: hpt code GAMMA --no-default)")
	if got := f.runs[len(f.runs)-1].dir; got != other {
		t.Errorf("ran in %s", got)
	}
	// also from scripts
	f.Interactive = false
	f.check([]string{"code", "gamma", "--cd"}, 0, other)

	// the other command and plain "hpt NAME" still ask
	f.answers("1\nn\nn\n")
	f.check([]string{"claude", "gamma"}, 0, "")
	f.says("Several folders match")
	f.answers("1\n")
	f.check([]string{"gamma"}, 0, home)
	if strings.Contains(f.errText.String(), "every time") {
		t.Error("plain hpt NAME never remembers")
	}

	// --no-default forgets, shows the list and runs the pick
	for _, flag := range []string{"--no-default", "-no-default"} {
		f.answers("1\nn\nn\n")
		f.check([]string{"code", "gamma", flag}, 0, "")
		f.says("Several folders match")
		if got := f.runs[len(f.runs)-1].dir; got != home {
			t.Errorf("ran in %s", got)
		}
		f.answers("n\n")
		f.Interactive = false
		f.check([]string{"code", "gamma"}, 1, "")
		f.says("several folders match")
	}
}

func TestRememberedFolderGone(t *testing.T) {
	f := newFixture(t)
	state.SetDefault(f.Defaults, "code", "gamma", f.path("gone"))

	// a script is told the matches and nothing is changed
	f.check([]string{"code", "gamma"}, 1, "")
	if _, ok := state.Default(f.Defaults, "code", "gamma"); !ok {
		t.Error("a non-interactive run must not change what is saved")
	}
	// at a prompt the entry is dropped and the list shown
	f.answers("1\nn\nn\n")
	f.check([]string{"code", "gamma"}, 0, "")
	f.says("Several folders match")
	if _, ok := state.Default(f.Defaults, "code", "gamma"); ok {
		t.Error("the gone folder should be forgotten")
	}
}

func TestNothingRememberedWithoutAPick(t *testing.T) {
	f := newFixture(t)
	for _, args := range [][]string{{"code", "alpha"}, {"code", "./later"}} {
		f.answers("n\n")
		f.check(args, 0, "")
		if strings.Contains(f.errText.String(), "every time") {
			t.Errorf("%v: one match or a path has nothing to remember", args)
		}
	}
}
