package app

import (
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/state"
)

const recentShown = 20

// agent is a command that can continue its last session in a folder.
type agent struct {
	name   string
	resume []string
}

func agents(list []config.Command) []agent {
	var out []agent
	for _, c := range list {
		if c.Resume != "" {
			out = append(out, agent{c.Name, strings.Fields(c.Resume)})
		}
	}
	return out
}

func named(all []agent, name string) (agent, bool) {
	for _, a := range all {
		if a.name == name {
			return a, true
		}
	}
	return agent{}, false
}

// record notes the agent before it starts, so a crash or reboot keeps it.
func (a *App) record(dir, tool string) {
	if err := state.Record(a.Recent, dir, tool, time.Now()); err != nil {
		fmt.Fprintln(a.Err, "hpt: could not record the folder:", err)
	}
}

// resumeIn runs one agent's resume command in dir. start is how to begin afresh there.
func (a *App) resumeIn(dir string, tool agent, start, mode string) (string, int) {
	a.record(dir, tool.name)
	code, err := a.Exec(dir, tool.resume)
	if err != nil {
		a.fail("hpt: %v", err)
		return "", code
	}
	if code != 0 && code != 130 { // 130: stopped with Ctrl-C
		fmt.Fprintf(a.Err, "hpt: %s could not resume in %s (exit %d). To start fresh: %s\n", tool.name, dir, code, start)
	}
	return a.follow(dir, mode), code
}

// resumeRecent is "hpt resume": pick from the folders agents were used in.
func (a *App) resumeRecent(all []agent, mode string) (string, int) {
	var visits []state.Visit
	var tools []agent
	var items []string
	for _, v := range state.Recents(a.Recent) {
		tool, ok := named(all, v.Tool)
		if fi, err := os.Stat(v.Path); !ok || err != nil || !fi.IsDir() {
			continue
		}
		visits, tools = append(visits, v), append(tools, tool)
		items = append(items, v.Path+"  ("+v.Tool+")")
		if len(items) == recentShown {
			break
		}
	}
	switch {
	case len(items) == 0:
		a.fail("hpt: no agent has been used yet. Start one first, for example: hpt %s NAME", example(all))
		return "", 1
	case !a.Interactive:
		a.fail("hpt: run interactively to choose a folder to resume:\n  %s", strings.Join(items, "\n  "))
		return "", 1
	}
	i, ok := a.pick("Resume where?", items)
	if !ok {
		return "", 1
	}
	dir := visits[i].Path
	return a.resumeIn(dir, tools[i], "hpt "+tools[i].name+" "+quote(dir), mode)
}

// agentFor is the agent last used in dir, or the one the user picks from those installed.
func (a *App) agentFor(all []agent, dir, target string) (agent, bool) {
	here, err := os.Stat(dir)
	if err == nil {
		for _, v := range state.Recents(a.Recent) {
			tool, known := named(all, v.Tool)
			if !known {
				continue
			}
			// the same folder may be spelled differently (case, short names)
			if there, err := os.Stat(v.Path); err == nil && os.SameFile(here, there) {
				return tool, true
			}
		}
	}
	var installed []agent
	var names []string
	for _, tool := range all {
		if a.Installed(tool.resume[0]) {
			installed, names = append(installed, tool), append(names, tool.name)
		}
	}
	switch {
	case len(installed) == 0:
		a.fail("hpt: no agent recorded for %s, and no agent hpt knows is installed", dir)
		return agent{}, false
	case !a.Interactive:
		a.fail("hpt: no agent recorded for %s. Start one with: hpt %s %s", dir, names[0], quote(target))
		return agent{}, false
	}
	i, ok := a.pick(fmt.Sprintf("Which agent should resume in %s?", dir), names)
	if !ok {
		return agent{}, false
	}
	return installed[i], true
}

func example(all []agent) string {
	if len(all) == 0 {
		return "claude"
	}
	return all[0].name
}

// quote makes a target safe to copy into a command line.
func quote(s string) string {
	if strings.ContainsAny(s, " \t&;()'$") {
		return `"` + s + `"`
	}
	return s
}
