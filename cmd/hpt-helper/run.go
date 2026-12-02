package main

import (
	"os"
	"os/exec"
	"slices"
	"strings"

	"golang.org/x/term"

	"github.com/debarjunthakur/hpt/internal/app"
	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/ipc"
	"github.com/debarjunthakur/hpt/internal/launch"
	"github.com/debarjunthakur/hpt/internal/watch"
)

// cmdRun is what the shell functions call:
//
//	hpt-helper run --cd-file FILE [--error-file FILE] [--tty 0|1] <the user's arguments>
//
// The folder the shell should change to, if any, is written to the cd file.
// PowerShell passes an error file so it can report errors the PowerShell way.
func cmdRun(args []string) error {
	options := map[string]string{"--cd-file": "", "--error-file": "", "--tty": ""}
	for len(args) >= 2 {
		if _, ours := options[args[0]]; !ours {
			break
		}
		options[args[0]] = args[1]
		args = args[2:]
	}
	a := &app.App{
		In: os.Stdin, Err: os.Stderr,
		// A shell knows better than we do: under mintty our input is a pipe even at a prompt.
		Interactive: options["--tty"] == "1" || (options["--tty"] == "" && term.IsTerminal(int(os.Stdin.Fd()))),
		Lookup:      lookup,
		Commands:    config.Commands,
		Exec:        launch.Run,
		Ignore:      cmdIgnore,
	}
	if fzf, err := exec.LookPath("fzf"); err == nil {
		a.Pick = func(items []string) (int, bool) { return pickFzf(fzf, items) }
	}
	if path := options["--error-file"]; path != "" {
		f, err := os.OpenFile(path, os.O_WRONLY|os.O_TRUNC, 0o600)
		if err != nil {
			return err
		}
		defer f.Close()
		a.Errors = f
	}
	cd, code := a.Run(args)
	if cd != "" && options["--cd-file"] != "" {
		if err := os.WriteFile(options["--cd-file"], []byte(cd+"\n"), 0o600); err != nil {
			return err
		}
	}
	return exitCode(code)
}

// exitCode carries a status to main without skipping deferred closes.
type exitCode int

func (c exitCode) Error() string { return "exit status" }

func lookup(name string) []string {
	f := lookupFlags{limit: 50, text: name}
	lines, err := ipc.Request("query", watch.QueryArg(f.limit, f.all, f.text))
	if err != nil {
		lines = lookupCache("query", f)
	}
	return lines
}

func pickFzf(fzf string, items []string) (int, bool) {
	cmd := exec.Command(fzf, "--height=40%", "--reverse", "--prompt=hpt> ")
	cmd.Stdin = strings.NewReader(strings.Join(items, "\n") + "\n")
	cmd.Stderr = os.Stderr
	out, err := cmd.Output()
	if err != nil {
		return 0, false
	}
	i := slices.Index(items, strings.TrimRight(string(out), "\r\n"))
	return i, i >= 0
}
