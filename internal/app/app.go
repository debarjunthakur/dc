// Package app is the brain of the hpt shell function: it parses what the user
// typed, finds folders, runs tools and says where the shell should go.
package app

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/launch"
	"github.com/debarjunthakur/hpt/internal/picker"
	"github.com/debarjunthakur/hpt/internal/state"
)

const usage = `usage: hpt                      go to the home folder
       hpt NAME                 go to the folder called NAME (picker when several match)
       hpt COMMAND TARGET       run COMMAND in TARGET (code, claude, opencode, ...; list: hpt-helper commands)
       hpt resume NAME          go on with the last agent session in NAME
       hpt resume               pick from the folders you used agents in
       hpt COMMAND A B C        one tab or window each (also: hpt resume A B C)
       hpt ignore NAME...       never index folders called NAME (hpt ignore AppData)
       hpt PATH                 same as cd PATH (hpt .., hpt ../.., hpt ~, hpt -, hpt /abs/path)
       hpt cd PATH              the same, spelled out
       hpt --update             update hpt to the latest release
flags: --cd          always change this shell to the folder after COMMAND, no question
       --no-cd       never change this shell's folder after COMMAND, no question
       --no-default  forget the folder remembered for COMMAND NAME and choose again
TARGET is a name from the index, or a path (., .., ../.., ~, anything with a slash).
`

// App holds everything `hpt-helper run` talks to, so tests can replace it.
type App struct {
	In          io.Reader // answers to questions
	Err         io.Writer // questions and messages
	Errors      io.Writer // what went wrong; Err when nil
	Interactive bool
	Defaults    string // file of remembered folder choices
	Recent      string // file of the agents last used per folder
	Installed   func(program string) bool
	Open        func([]launch.Job) []launch.Job // tabs or windows; returns those it could not open

	Lookup   func(name string) []string
	Commands func() ([]config.Command, error)
	Exec     func(dir string, argv []string) (int, error)
	Ignore   func(names []string) error
	Pick     func(title string, items []string) (int, bool) // nil: a numbered list on Err
}

// Run handles the user's arguments. cd is the folder the shell should change to
// ("" to stay where it is) and code is the exit status.
func (a *App) Run(args []string) (cd string, code int) {
	mode, forget := "", false
	var words []string
	for _, arg := range args {
		switch arg {
		case "--cd", "--no-cd":
			mode = arg
		case "--no-default", "-no-default":
			forget = true
		case "--help", "-h":
			fmt.Fprint(a.Err, usage)
			return "", 0
		default:
			words = append(words, arg)
		}
	}
	switch {
	case len(words) == 0:
		return config.Home(), 0
	case len(words) == 1 && words[0] != "resume":
		dir, _, ok := a.resolve(words[0])
		if !ok {
			return "", 1
		}
		return dir, 0
	case words[0] == "ignore":
		if err := a.Ignore(words[1:]); err != nil {
			a.fail("hpt-helper: %v", err)
			return "", 1
		}
		return "", 0
	}
	return a.command(words[0], words[1:], mode, forget)
}

// command runs "hpt NAME TARGET".
func (a *App) command(name string, targets []string, mode string, forget bool) (string, int) {
	list, err := a.Commands()
	if err != nil {
		a.fail("hpt: %v", err)
		return "", 1
	}
	var argv []string
	var cmd config.Command
	known := []string{"cd", "ignore"}
	for _, c := range list {
		known = append(known, c.Name)
		if c.Name == name {
			cmd, argv = c, strings.Fields(c.Run)
		}
	}
	known = append(known, "resume")
	resuming := name == "resume"
	if argv == nil && !resuming {
		a.fail("hpt: unknown command '%s'. Known commands: %s\n    Add more to %s, or use: hpt NAME",
			name, strings.Join(known, " "), filepath.Join(config.SettingsDir(), "commands"))
		return "", 1
	}
	if resuming && len(targets) == 0 {
		return a.resumeRecent(agents(list), mode)
	}
	if len(targets) > 1 {
		if resuming {
			cmd = config.Command{Name: "resume"}
		}
		return a.several(cmd, agents(list), targets, mode, forget)
	}
	dir, ok := a.resolveFor(name, targets[0], forget)
	if !ok {
		return "", 1
	}
	if resuming {
		tool, ok := a.agentFor(agents(list), dir, targets[0])
		if !ok {
			return "", 1
		}
		return a.resumeIn(dir, tool, "hpt "+tool.name+" "+quote(targets[0]), mode)
	}
	if cmd.Resume != "" {
		a.record(dir, name)
	}
	code, err := a.Exec(dir, argv)
	if err != nil {
		a.fail("hpt: %v", err)
		return "", code
	}
	return a.follow(dir, mode), code
}

// follow decides whether the shell goes to dir after a command ran there.
func (a *App) follow(dir, mode string) string {
	switch {
	case mode == "--cd":
		return dir
	case mode == "--no-cd" || !a.Interactive || isCurrent(dir):
		return ""
	}
	if a.confirm("Do you want that location opened in this shell session as well? [y/N] ") {
		return dir
	}
	return ""
}

func (a *App) confirm(question string) bool {
	fmt.Fprint(a.Err, question)
	line, _ := picker.ReadLine(a.In)
	switch strings.ToLower(strings.TrimSpace(line)) {
	case "y", "yes":
		return true
	}
	return false
}

// resolveFor resolves the target of "hpt command target": a choice made before
// is used again, and a new choice among several folders can be remembered.
func (a *App) resolveFor(command, target string, forget bool) (string, bool) {
	if IsPath(target) {
		dir, _, ok := a.resolve(target)
		return dir, ok
	}
	if forget {
		a.forget(command, target)
	} else if dir, ok := state.Default(a.Defaults, command, target); ok {
		if fi, err := os.Stat(dir); err == nil && fi.IsDir() {
			fmt.Fprintf(a.Err, "hpt: opening %s (remembered; to choose again: hpt %s %s --no-default)\n", dir, command, target)
			return dir, true
		}
		if a.Interactive {
			fmt.Fprintf(a.Err, "hpt: the remembered folder %s is gone\n", dir)
			a.forget(command, target)
		}
	}
	dir, picked, ok := a.resolve(target)
	if picked && a.Interactive && a.confirm("Open this folder every time? [y/N] ") {
		if err := state.SetDefault(a.Defaults, command, target, dir); err != nil {
			a.fail("hpt: could not remember the folder: %v", err)
		}
	}
	return dir, ok
}

func (a *App) forget(command, name string) {
	if err := state.Forget(a.Defaults, command, name); err != nil {
		a.fail("hpt: could not forget the folder: %v", err)
	}
}

// resolve turns a target into a folder; picked says the user chose among several.
// It reports why it could not, unless the user cancelled.
func (a *App) resolve(target string) (dir string, picked, ok bool) {
	if IsPath(target) {
		p := target
		if p == "~" || strings.HasPrefix(p, "~/") || strings.HasPrefix(p, `~\`) {
			p = filepath.Join(config.Home(), p[1:])
		}
		if abs, err := filepath.Abs(p); err == nil {
			if fi, err := os.Stat(abs); err == nil && fi.IsDir() {
				return abs, false, true
			}
		}
		a.fail("hpt: no such folder: %s", target)
		return "", false, false
	}
	found := a.Lookup(target)
	switch {
	case len(found) == 0:
		a.fail("hpt: no folder named '%s' (new folders appear on their own while the watcher runs; otherwise run: hpt-helper scan)", target)
		return "", false, false
	case len(found) == 1:
		return found[0], false, true
	case !a.Interactive:
		a.fail("hpt: several folders match; run interactively to choose:\n  %s", strings.Join(found, "\n  "))
		return "", false, false
	}
	i, ok := a.pick(fmt.Sprintf("Several folders match '%s':", target), found)
	if !ok {
		return "", false, false
	}
	return found[i], true, true
}

func (a *App) pick(title string, items []string) (int, bool) {
	if a.Pick != nil {
		return a.Pick(title, items)
	}
	return picker.Numbered(a.In, a.Err, title, items)
}

func (a *App) fail(format string, args ...any) {
	w := a.Errors
	if w == nil {
		w = a.Err
	}
	fmt.Fprintf(w, format+"\n", args...)
}

var drive = regexp.MustCompile(`^[A-Za-z]:`)

// IsPath reports whether a target is a literal path, never looked up in the index.
func IsPath(t string) bool {
	return t == "." || t == ".." || t == "~" || strings.HasPrefix(t, "~/") || strings.HasPrefix(t, `~\`) ||
		strings.ContainsAny(t, `/\`) || (runtime.GOOS == "windows" && drive.MatchString(t))
}

func isCurrent(dir string) bool {
	wd, err := os.Getwd()
	if err != nil {
		return false
	}
	a, errA := os.Stat(wd)
	b, errB := os.Stat(dir)
	return errA == nil && errB == nil && os.SameFile(a, b)
}
