package launch

import (
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

// world builds an Env: the variables set and the programs installed.
func world(goos string, vars map[string]string, installed ...string) Env {
	have := map[string]bool{}
	for _, p := range installed {
		have[p] = true
	}
	return Env{
		GOOS:        goos,
		Interactive: true,
		Getenv:      func(k string) string { return vars[k] },
		LookPath: func(p string) (string, error) {
			if have[p] {
				return p, nil
			}
			return "", errors.New("not found")
		},
		Parents: func() []string { return strings.Fields(vars["parents"]) },
	}
}

func names(plan []Strategy) []string {
	out := []string{}
	for _, s := range plan {
		out = append(out, s.Name)
	}
	return out
}

type vars = map[string]string

func TestFallbackOrder(t *testing.T) {
	desktop := []string{"x-terminal-emulator", "xterm", "tmux"}
	for _, c := range []struct {
		name string
		env  Env
		want []string
	}{
		{"inside tmux, with everything else too", world("linux", vars{"TMUX": "x", "GNOME_TERMINAL_SCREEN": "x", "DISPLAY": ":0"}, append(desktop, "gnome-terminal")...),
			[]string{"tmux window", "GNOME Terminal tab", "x-terminal-emulator window", "gnome-terminal window", "xterm window"}},
		{"inside zellij", world("linux", vars{"ZELLIJ": "0"}, "zellij"), []string{"zellij tab"}},
		{"inside screen", world("linux", vars{"STY": "1.x"}, "screen"), []string{"screen window"}},
		{"Windows Terminal", world("windows", vars{"WT_SESSION": "x"}, "wt"), []string{"Windows Terminal tab", "console window"}},
		{"old Windows console", world("windows", vars{}), []string{"console window"}},
		{"iTerm2", world("darwin", vars{"TERM_PROGRAM": "iTerm.app"}, "osascript"), []string{"iTerm2 tab", "Terminal window"}},
		{"Terminal.app", world("darwin", vars{"TERM_PROGRAM": "Apple_Terminal"}, "osascript"), []string{"Terminal window"}},
		{"kitty", world("linux", vars{"KITTY_WINDOW_ID": "1", "WAYLAND_DISPLAY": "w"}, "kitty"), []string{"kitty tab", "kitty window"}},
		{"WezTerm", world("windows", vars{"TERM_PROGRAM": "WezTerm", "WEZTERM_PANE": "0", "WT_SESSION": "inherited"}, "wezterm", "wt"), []string{"WezTerm tab", "console window"}},
		{"Konsole", world("linux", vars{"KONSOLE_VERSION": "1"}, "konsole"), []string{"Konsole tab"}},
		{"XFCE", world("linux", vars{"parents": "bash xfce4-terminal init", "DISPLAY": ":0"}, "xfce4-terminal"), []string{"XFCE Terminal tab", "xfce4-terminal window"}},
		{"VS Code started from Windows Terminal", world("windows", vars{"TERM_PROGRAM": "vscode", "WT_SESSION": "x"}, "wt"), []string{"console window"}},
		{"VS Code on Linux", world("linux", vars{"TERM_PROGRAM": "vscode", "GNOME_TERMINAL_SCREEN": "x", "DISPLAY": ":0"}, "gnome-terminal"), []string{"gnome-terminal window"}},
		{"over SSH with tmux installed", world("linux", vars{"SSH_CONNECTION": "x", "DISPLAY": "forwarded", "KITTY_WINDOW_ID": "1"}, append(desktop, "kitty")...), []string{"tmux session"}},
		{"over SSH, nothing", world("linux", vars{"SSH_TTY": "/dev/pts/0"}), []string{}},
		{"over SSH into Windows", world("windows", vars{"SSH_CONNECTION": "x"}), []string{}},
		{"no display", world("linux", vars{}, "xterm"), []string{}},
	} {
		if got := names(Plan(c.env, "/h/hpt-helper")); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: %q, want %q", c.name, got, c.want)
		}
	}
	script := world("linux", vars{}, "tmux")
	script.Interactive = false
	if got := names(Plan(script, "h")); len(got) != 0 {
		t.Errorf("a script cannot attach to a tmux session: %q", got)
	}
}

func TestExactCommands(t *testing.T) {
	const helper, file = "/o p/hpt-helper", "/d;x/j1.json"
	jobs := []string{file, "/d/j2.json"}
	steps := func(env Env, name string) []Step {
		for _, s := range Plan(env, helper) {
			if s.Name == name {
				return s.Steps(jobs)
			}
		}
		t.Fatalf("no strategy %q", name)
		return nil
	}
	first := func(env Env, name string) []string { return steps(env, name)[0].Argv }
	check := func(what string, got, want []string) {
		t.Helper()
		if !reflect.DeepEqual(got, want) {
			t.Errorf("%s:\n got  %q\n want %q", what, got, want)
		}
	}
	quoted := `'/o p/hpt-helper' tab '/d;x/j1.json'`
	check("tmux", first(world("linux", vars{"TMUX": "x"}, "tmux"), "tmux window"), []string{"tmux", "new-window", quoted})
	check("screen", first(world("linux", vars{"STY": "x"}, "screen"), "screen window"), []string{"screen", "-X", "screen", helper, "tab", file})
	// wt splits on ";" even inside quotes
	check("wt", first(world("windows", vars{"WT_SESSION": "x"}, "wt"), "Windows Terminal tab"), []string{"wt", "-w", "0", "new-tab", helper, "tab", `/d\;x/j1.json`})
	check("kitty", first(world("linux", vars{"KITTY_WINDOW_ID": "1"}, "kitty"), "kitty tab"), []string{"kitty", "@", "launch", "--type=tab", helper, "tab", file})
	check("wezterm", first(world("linux", vars{"WEZTERM_PANE": "0"}, "wezterm"), "WezTerm tab"), []string{"wezterm", "cli", "spawn", "--", helper, "tab", file})
	check("gnome", first(world("linux", vars{"GNOME_TERMINAL_SCREEN": "x"}, "gnome-terminal"), "GNOME Terminal tab"), []string{"gnome-terminal", "--tab", "--", helper, "tab", file})
	check("konsole", first(world("linux", vars{"KONSOLE_VERSION": "1"}, "konsole"), "Konsole tab"), []string{"konsole", "--new-tab", "-e", helper, "tab", file})
	check("xfce", first(world("linux", vars{"parents": "xfce4-terminal"}, "xfce4-terminal"), "XFCE Terminal tab"), []string{"xfce4-terminal", "--tab", "-x", helper, "tab", file})
	check("xterm", first(world("linux", vars{"DISPLAY": ":0"}, "xterm"), "xterm window"), []string{"xterm", "-e", helper, "tab", file})
	check("console", first(world("windows", vars{}), "console window"), []string{helper, "tab", "--console", file})
	check("iTerm2", first(world("darwin", vars{"TERM_PROGRAM": "iTerm.app"}, "osascript"), "iTerm2 tab"), []string{"osascript",
		"-e", `tell application "iTerm2" to tell current window to create tab with default profile`,
		"-e", `tell application "iTerm2" to tell current session of current window to write text "exec '/o p/hpt-helper' tab '/d;x/j1.json'"`})
	check("Terminal.app", first(world("darwin", vars{"TERM_PROGRAM": "Apple_Terminal"}, "osascript"), "Terminal window"), []string{"osascript",
		"-e", `tell application "Terminal" to do script "exec '/o p/hpt-helper' tab '/d;x/j1.json'"`,
		"-e", `tell application "Terminal" to activate`})

	z := steps(world("linux", vars{"ZELLIJ": "0"}, "zellij"), "zellij tab")[0]
	check("zellij", z.Argv, []string{"zellij", "action", "new-tab", "--layout", file + ".kdl"})
	if z.File != file+".kdl" || !strings.Contains(z.Content, `pane command="/o p/hpt-helper" {`) || !strings.Contains(z.Content, `args "tab" "/d;x/j1.json"`) {
		t.Errorf("layout %s:\n%s", z.File, z.Content)
	}

	s := steps(world("linux", vars{}, "tmux"), "tmux session")
	if len(s) != 3 || s[2].How != Attach || s[2].Opens != 0 {
		t.Fatalf("session steps: %+v", s)
	}
	session := s[0].Argv[4]
	check("new session", s[0].Argv, []string{"tmux", "new-session", "-d", "-s", session, quoted})
	check("next window", s[1].Argv, []string{"tmux", "new-window", "-t", session + ":", `'/o p/hpt-helper' tab '/d/j2.json'`})
	check("attach", s[2].Argv, []string{"tmux", "attach-session", "-t", session})
}

func TestShellQuote(t *testing.T) {
	if got := shQuote(`a'b $x`); got != `'a'\''b $x'` {
		t.Errorf("%s", got)
	}
}

func TestOpenFallsThrough(t *testing.T) {
	each := func(name string) Strategy {
		return Strategy{Name: name, Steps: func(files []string) []Step {
			var s []Step
			for _, f := range files {
				s = append(s, Step{Argv: []string{name, f}, Opens: 1})
			}
			return s
		}}
	}
	jobs := []Job{{Dir: "/1", Argv: []string{"claude"}}, {Dir: "/2", Argv: []string{"claude"}}, {Dir: "/3", Argv: []string{"claude"}}}
	var ran []string
	run := func(fail func(name string, n int) bool) func(Step) error {
		counts := map[string]int{}
		ran = nil
		return func(s Step) error {
			counts[s.Argv[0]]++
			ran = append(ran, s.Argv[0])
			if fail(s.Argv[0], counts[s.Argv[0]]) {
				return errors.New("no")
			}
			return nil
		}
	}
	plan := []Strategy{each("first"), each("second")}
	dir := t.TempDir()

	// the first opens one folder and then fails: the second takes over from the second folder
	rest, err := Open(plan, jobs, dir, run(func(name string, n int) bool { return name == "first" && n == 2 }))
	if err != nil || len(rest) != 0 || !reflect.DeepEqual(ran, []string{"first", "first", "second", "second"}) {
		t.Errorf("rest %v err %v ran %v", rest, err, ran)
	}
	// nothing works: everything is left for running one after another
	rest, _ = Open(plan, jobs, dir, run(func(string, int) bool { return true }))
	if !reflect.DeepEqual(rest, jobs) || !reflect.DeepEqual(ran, []string{"first", "second"}) {
		t.Errorf("rest %v ran %v", rest, ran)
	}
}

func TestJobFiles(t *testing.T) {
	dir := t.TempDir()
	job := Job{Dir: `C:\a b\ü;&%x'"`, Argv: []string{"claude", "--continue"}, Path: "/p", Hint: "hpt claude x"}
	file, err := writeJob(dir, job)
	if err != nil {
		t.Fatal(err)
	}
	got, err := readJob(file)
	if err != nil || !reflect.DeepEqual(got, job) {
		t.Errorf("%+v %v", got, err)
	}
	if _, err := os.Stat(file); err == nil {
		t.Error("a job is read once")
	}
}

// A tab runs the tool in the folder with the PATH of the shell that asked, then
// leaves a shell there.
func TestTab(t *testing.T) {
	self, _ := os.Executable()
	dir, _ := filepath.EvalSymlinks(t.TempDir())
	dir = filepath.Join(dir, "p;&% q'x")
	os.Mkdir(dir, 0o755)
	out := filepath.Join(t.TempDir(), "out")
	t.Setenv("HPT_TEST_CHILD", out)
	t.Setenv("HPT_TEST_EXIT", "3")
	t.Setenv("HPT_TEST_APPEND", "1")
	t.Setenv("PATH", "before")
	file, err := writeJob(t.TempDir(), Job{Dir: dir, Argv: []string{self, "tool"}, Path: filepath.Dir(self), Shell: self, Hint: "hpt claude x"})
	if err != nil {
		t.Fatal(err)
	}
	var said strings.Builder
	t.Chdir(t.TempDir()) // Tab changes folder: come back after
	if err := Tab(file, &said); err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(out)
	lines := strings.Split(strings.TrimSpace(string(b)), "\n")
	if len(lines) != 2 || !strings.HasSuffix(lines[0], "p;&% q'x|tool") || !strings.HasSuffix(lines[1], "p;&% q'x|-i") {
		t.Errorf("tool then shell, both in the folder: %q", lines)
	}
	if os.Getenv("PATH") != filepath.Dir(self) {
		t.Errorf("PATH %q", os.Getenv("PATH"))
	}
	if !strings.Contains(said.String(), "To start fresh: hpt claude x") {
		t.Errorf("said %q", said.String())
	}
}
