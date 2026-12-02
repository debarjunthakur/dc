package app

import (
	"fmt"
	"strings"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/launch"
	"github.com/debarjunthakur/hpt/internal/picker"
)

// several runs "hpt COMMAND A B C" (or resume). Every folder and choice is
// settled first: if one cannot be, nothing is opened. The current shell stays put.
func (a *App) several(cmd config.Command, all []agent, targets []string, mode string, forget bool) (string, int) {
	if mode == "--cd" {
		a.fail("hpt: --cd cannot go to several folders")
		return "", 1
	}
	resuming := cmd.Name == "resume"
	var jobs []launch.Job
	var tools []string // the agent to record for each job, "" for none
	for _, target := range targets {
		dir, ok := a.resolveFor(cmd.Name, target, forget)
		if !ok {
			return "", 1
		}
		job, tool := launch.Job{Dir: dir, Argv: strings.Fields(cmd.Run)}, ""
		switch {
		case resuming:
			found, ok := a.agentFor(all, dir, target)
			if !ok {
				return "", 1
			}
			job.Argv, job.Hint, tool = found.resume, "hpt "+found.name+" "+quote(target), found.name
		case cmd.Resume != "":
			tool = cmd.Name
		}
		jobs, tools = append(jobs, job), append(tools, tool)
	}
	for i, job := range jobs {
		if tools[i] != "" {
			a.record(job.Dir, tools[i])
		}
	}
	if cmd.GUI { // opens its own window and returns: run it once per folder
		code := 0
		for _, job := range jobs {
			c, err := a.Exec(job.Dir, job.Argv)
			if err != nil {
				a.fail("hpt: %v", err)
			}
			code = max(code, c)
		}
		return "", code
	}
	rest := a.Open(jobs)
	return "", a.inTurn(rest, len(jobs))
}

// inTurn is the way that always works: one tool after another in this terminal.
func (a *App) inTurn(jobs []launch.Job, total int) int {
	status := 0
	for i, job := range jobs {
		next := fmt.Sprintf("(%d/%d): %s in %s", total-len(jobs)+i+1, total, job.Argv[0], job.Dir)
		if i == 0 || !a.Interactive {
			fmt.Fprintf(a.Err, "hpt: one after another here %s\n", next)
		} else {
			fmt.Fprintf(a.Err, "hpt: Next %s. Enter to open, q to stop: ", next)
			line, ok := picker.ReadLine(a.In)
			if !ok || strings.EqualFold(strings.TrimSpace(line), "q") {
				break
			}
		}
		code, err := a.Exec(job.Dir, job.Argv)
		if err != nil {
			a.fail("hpt: %v", err)
		}
		if code != 0 && code != 130 {
			status = code
			if job.Hint != "" {
				fmt.Fprintf(a.Err, "hpt: %s could not resume in %s (exit %d). To start fresh: %s\n", job.Argv[0], job.Dir, code, job.Hint)
			}
		}
	}
	return status
}
