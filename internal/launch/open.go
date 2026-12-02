package launch

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"time"
)

// Job is one tool to start in one folder, in a tab or window of its own.
type Job struct {
	Dir   string
	Argv  []string
	Path  string `json:",omitempty"` // PATH of the shell that asked: a new tab may have another
	Msys  string `json:",omitempty"` // MSYSTEM of Git Bash
	Shell string `json:",omitempty"` // the shell to leave in the tab
	Hint  string `json:",omitempty"` // how to start afresh, if the tool fails
}

// How a step is run.
const (
	Wait    = iota // run it; its exit status says whether it worked
	Detach         // a terminal program that stays open: start it and leave it
	Console        // Windows: the same, in a new console window
	Attach         // takes over this terminal
)

// Step is one command a strategy runs.
type Step struct {
	Argv    []string
	How     int
	Opens   int    // how many folders have a tab once it succeeds
	File    string // written before running, with Content
	Content string
}

// Strategy is one way to give each job file its own tab or window.
type Strategy struct {
	Name  string
	Steps func(files []string) []Step
}

// Env is what choosing a strategy looks at, so tests can describe any machine.
type Env struct {
	GOOS        string
	Interactive bool
	Getenv      func(string) string
	LookPath    func(string) (string, error)
	Parents     func() []string // names of parent processes, for terminals that set no variable
}

// SystemEnv describes the machine we are on.
func SystemEnv(interactive bool) Env {
	return Env{GOOS: runtime.GOOS, Interactive: interactive, Getenv: os.Getenv, LookPath: lookPath, Parents: parents}
}

// Plan lists the ways to open tabs or windows here, best first:
// the multiplexer we are in, tabs of the current terminal, new windows of the
// desktop, a new tmux session. When all fail the folders run one after another.
func Plan(env Env, helper string) []Strategy {
	var plan []Strategy
	has := func(program string) bool { _, err := env.LookPath(program); return err == nil }
	set := func(name string) bool { return env.Getenv(name) != "" }
	command := func(file string) string { return shQuote(helper) + " tab " + shQuote(file) }
	// each: one command per folder
	each := func(name string, how int, argv func(file string) []string) {
		plan = append(plan, Strategy{name, func(files []string) []Step {
			var steps []Step
			for _, file := range files {
				steps = append(steps, Step{Argv: argv(file), How: how, Opens: 1})
			}
			return steps
		}})
	}
	// after: the program and its own arguments, then the helper
	after := func(name string, how int, argv ...string) {
		if has(argv[0]) {
			each(name, how, func(file string) []string { return append(slices.Clone(argv), helper, "tab", file) })
		}
	}

	if set("TMUX") && has("tmux") {
		each("tmux window", Wait, func(f string) []string { return []string{"tmux", "new-window", command(f)} })
	}
	if set("ZELLIJ") && has("zellij") {
		plan = append(plan, Strategy{"zellij tab", func(files []string) []Step {
			var steps []Step
			for _, f := range files {
				layout := f + ".kdl"
				steps = append(steps, Step{Argv: []string{"zellij", "action", "new-tab", "--layout", layout}, Opens: 1,
					File: layout, Content: zellijLayout(helper, f)})
			}
			return steps
		}})
	}
	if set("STY") && has("screen") {
		after("screen window", Wait, "screen", "-X", "screen")
	}

	// Over SSH the terminal and the desktop are on the other machine.
	remote := set("SSH_CONNECTION") || set("SSH_TTY")
	terminalApp := func() {
		each("Terminal window", Wait, func(f string) []string {
			return []string{"osascript",
				"-e", `tell application "Terminal" to do script ` + appleString("exec "+command(f)),
				"-e", `tell application "Terminal" to activate`}
		})
	}
	if !remote {
		program := env.Getenv("TERM_PROGRAM")
		switch { // TERM_PROGRAM first: other variables may be inherited from the terminal that started this one
		case program == "vscode": // no way to open its tabs from outside
		case program == "iTerm.app" && has("osascript"):
			each("iTerm2 tab", Wait, func(f string) []string {
				return []string{"osascript",
					"-e", `tell application "iTerm2" to tell current window to create tab with default profile`,
					"-e", `tell application "iTerm2" to tell current session of current window to write text ` + appleString("exec "+command(f))}
			})
		case program == "Apple_Terminal": // a tab needs the Accessibility permission, a window does not
		case program == "WezTerm" || set("WEZTERM_PANE"):
			after("WezTerm tab", Wait, "wezterm", "cli", "spawn", "--")
		case set("KITTY_WINDOW_ID"): // works when kitty allows remote control; otherwise we fall through
			after("kitty tab", Wait, "kitty", "@", "launch", "--type=tab")
		case set("WT_SESSION") && has("wt"):
			// wt takes ";" as the start of its next command, even inside quotes
			each("Windows Terminal tab", Wait, func(f string) []string {
				argv := []string{"wt", "-w", "0", "new-tab", helper, "tab", f}
				for i := range argv {
					argv[i] = strings.ReplaceAll(argv[i], ";", `\;`)
				}
				return argv
			})
		case set("GNOME_TERMINAL_SCREEN"):
			after("GNOME Terminal tab", Wait, "gnome-terminal", "--tab", "--")
		case set("KONSOLE_VERSION"):
			after("Konsole tab", Detach, "konsole", "--new-tab", "-e")
		case env.GOOS == "linux" && slices.Contains(env.Parents(), "xfce4-terminal"):
			after("XFCE Terminal tab", Detach, "xfce4-terminal", "--tab", "-x")
		}

		switch env.GOOS {
		case "windows":
			each("console window", Console, func(f string) []string { return []string{helper, "tab", "--console", f} })
		case "darwin":
			if has("osascript") {
				terminalApp()
			}
		default:
			if set("DISPLAY") || set("WAYLAND_DISPLAY") {
				for _, w := range [][]string{
					{"x-terminal-emulator", "-e"}, {"gnome-terminal", "--window", "--"}, {"konsole", "-e"},
					{"xfce4-terminal", "-x"}, {"kitty"}, {"wezterm", "start", "--"}, {"alacritty", "-e"}, {"foot"}, {"xterm", "-e"},
				} {
					after(w[0]+" window", Detach, w...)
				}
			}
		}
	}

	if env.Interactive && !set("TMUX") && has("tmux") {
		plan = append(plan, Strategy{"tmux session", func(files []string) []Step {
			session := fmt.Sprintf("hpt-%d", os.Getpid())
			steps := []Step{{Argv: []string{"tmux", "new-session", "-d", "-s", session, command(files[0])}, Opens: 1}}
			for _, f := range files[1:] {
				steps = append(steps, Step{Argv: []string{"tmux", "new-window", "-t", session + ":", command(f)}, Opens: 1})
			}
			return append(steps, Step{Argv: []string{"tmux", "attach-session", "-t", session}, How: Attach})
		}})
	}
	return plan
}

// shQuote quotes for sh, bash, zsh and fish alike.
func shQuote(s string) string { return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'" }

func appleString(s string) string {
	return `"` + strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(s) + `"`
}

func zellijLayout(helper, file string) string {
	q := func(s string) string { return `"` + strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(s) + `"` }
	return `layout {
    pane size=1 borderless=true {
        plugin location="zellij:tab-bar"
    }
    pane command=` + q(helper) + ` {
        args "tab" ` + q(file) + `
    }
    pane size=2 borderless=true {
        plugin location="zellij:status-bar"
    }
}
`
}

// Open gives every job a tab or window using the strategies in turn: when one
// fails, the next takes over from the first folder not yet opened. The jobs
// nothing could open are returned.
func Open(plan []Strategy, jobs []Job, dir string, run func(Step) error) ([]Job, error) {
	removeStale(dir)
	files := make([]string, len(jobs))
	for i, job := range jobs {
		f, err := writeJob(dir, job)
		if err != nil {
			return jobs, err
		}
		files[i] = f
	}
	opened := 0
	for _, strategy := range plan {
		if opened == len(files) {
			break
		}
		for _, step := range strategy.Steps(files[opened:]) {
			if step.File != "" {
				if err := os.WriteFile(step.File, []byte(step.Content), 0o600); err != nil {
					return jobs[opened:], err
				}
			}
			if err := run(step); err != nil {
				if step.How == Attach { // the folders are open; only showing them failed
					return nil, fmt.Errorf("could not attach; run: %s", strings.Join(step.Argv, " "))
				}
				break
			}
			opened += step.Opens
		}
	}
	for _, f := range files[opened:] {
		os.Remove(f)
	}
	return jobs[opened:], nil
}

// writeJob saves a job for "hpt-helper tab". Folders and arguments travel in the
// file, so no launcher ever sees a path it might read as syntax.
func writeJob(dir string, job Job) (string, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return "", err
	}
	f, err := os.CreateTemp(dir, "job-*.json")
	if err != nil {
		return "", err
	}
	defer f.Close()
	return f.Name(), json.NewEncoder(f).Encode(job)
}

func readJob(file string) (job Job, err error) {
	b, err := os.ReadFile(file)
	if err != nil {
		return job, err
	}
	os.Remove(file)
	return job, json.Unmarshal(b, &job)
}

// removeStale drops job files and layouts nobody picked up.
func removeStale(dir string) {
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		if info, err := e.Info(); err == nil && time.Since(info.ModTime()) > 24*time.Hour {
			os.Remove(filepath.Join(dir, e.Name()))
		}
	}
}

// Tab is the inside of a new tab: run the job's tool in its folder, then leave a
// shell there, so the tab stays open.
func Tab(file string, out io.Writer) error {
	job, err := readJob(file)
	if err != nil {
		return err
	}
	if job.Path != "" {
		os.Setenv("PATH", job.Path)
	}
	if job.Msys != "" {
		os.Setenv("MSYSTEM", job.Msys)
	}
	if err := os.Chdir(job.Dir); err != nil {
		return err
	}
	code, err := Run(job.Dir, job.Argv)
	if err != nil {
		fmt.Fprintln(out, "hpt:", err)
	}
	if code != 0 && code != 130 {
		fmt.Fprintf(out, "hpt: %s ended with status %d in %s\n", job.Argv[0], code, job.Dir)
		if job.Hint != "" {
			fmt.Fprintln(out, "hpt: To start fresh:", job.Hint)
		}
	}
	_, err = Run(job.Dir, shellCommand(job.Shell))
	return err
}

// shellCommand starts an interactive shell: the one the user came from, else their usual one.
func shellCommand(shell string) []string {
	if shell == "" {
		shell = os.Getenv("SHELL")
	}
	if shell == "" && runtime.GOOS == "windows" {
		shell = os.Getenv("ComSpec")
	}
	if shell == "" {
		shell = "/bin/sh"
	}
	switch strings.TrimSuffix(strings.ToLower(filepath.Base(shell)), ".exe") {
	case "pwsh", "powershell":
		return []string{shell, "-NoLogo"}
	case "cmd":
		return []string{shell}
	}
	return []string{shell, "-i"}
}
