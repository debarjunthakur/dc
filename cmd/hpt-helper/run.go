package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"

	"golang.org/x/term"

	"github.com/debarjunthakur/hpt/internal/app"
	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/ipc"
	"github.com/debarjunthakur/hpt/internal/launch"
	"github.com/debarjunthakur/hpt/internal/picker"
	"github.com/debarjunthakur/hpt/internal/watch"
)

// cmdRun is what the shell functions call:
//
//	hpt-helper run --cd-file FILE [--error-file FILE] [--tty 0|1] [--shell PATH] <the user's arguments>
//
// The folder the shell should change to, if any, is written to the cd file.
// PowerShell passes an error file so it can report errors the PowerShell way.
func cmdRun(args []string) error {
	options := map[string]string{"--cd-file": "", "--error-file": "", "--tty": "", "--shell": ""}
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
		Defaults:    config.DefaultsPath(),
		Recent:      config.RecentPath(),
		Installed:   launch.Available,
	}
	a.Pick = func(title string, items []string) (int, bool) { return picker.Pick(os.Stdin, os.Stderr, title, items) }
	a.Open = func(jobs []launch.Job) []launch.Job { return openTabs(jobs, a.Interactive, options["--shell"]) }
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

// openTabs gives each job a tab or window and returns those it could not.
func openTabs(jobs []launch.Job, interactive bool, shell string) []launch.Job {
	self, err := os.Executable()
	if err != nil {
		return jobs
	}
	for i := range jobs {
		jobs[i].Path, jobs[i].Msys, jobs[i].Shell = os.Getenv("PATH"), os.Getenv("MSYSTEM"), shell
	}
	rest, err := launch.Open(launch.Plan(launch.SystemEnv(interactive), self), jobs, filepath.Join(config.DataDir(), "jobs"), launch.RunStep)
	if err != nil {
		fmt.Fprintln(os.Stderr, "hpt:", err)
	}
	return rest
}

// cmdTab is what runs inside a new tab or window: "hpt-helper tab [--console] FILE".
func cmdTab(args []string) error {
	if len(args) > 1 && args[0] == "--console" {
		if err := launch.UseConsole(); err != nil {
			return err
		}
		args = args[1:]
	}
	if len(args) != 1 {
		return fmt.Errorf("usage: hpt-helper tab [--console] FILE")
	}
	err := launch.Tab(args[0], os.Stderr)
	var exit exitCode
	if err != nil && !errors.As(err, &exit) {
		fmt.Fprintln(os.Stderr, "hpt:", err)
		fmt.Fprint(os.Stderr, "Press Enter to close.")
		picker.ReadLine(os.Stdin) // a window that vanishes hides the reason
	}
	return nil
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
