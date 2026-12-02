// hpt-helper indexes folders and answers lookups for the hpt shell function.
package main

import (
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/ipc"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

const usage = `hpt-helper - folder index for hpt

Usage:
  hpt-helper scan                      rebuild the index now
  hpt-helper query [--limit N] [--all] NAME
                                      print matching folders, best first
  hpt-helper complete [--limit N] PREFIX
                                      print "name<TAB>path" for Tab completion
  hpt-helper ignore NAME...            never index folders with these names
  hpt-helper commands                  list the "hpt COMMAND TARGET" commands
  hpt-helper watch                     keep the index current (run by the service)
  hpt-helper status                    show watcher and index state
  hpt-helper paths                     print the data and settings folders
  hpt-helper init bash|zsh|fish|powershell
                                      print the shell integration script
  hpt-helper service install|remove|restart|stop|status
                                      manage the background watcher service
  hpt-helper --uninstall [--yes]       remove the service, cache and shell files
  hpt-helper --version | --help

Settings: HPT_ROOTS, the roots/exclude/commands files, and HPT_DATA_DIR are described in the README.
`

func main() {
	if err := run(os.Args[1:]); err != nil {
		var code exitCode
		if errors.As(err, &code) {
			os.Exit(int(code))
		}
		fmt.Fprintln(os.Stderr, "hpt-helper:", err)
		os.Exit(1)
	}
}

func run(args []string) error {
	if len(args) == 0 {
		fmt.Print(usage)
		return nil
	}
	rest := args[1:]
	switch args[0] {
	case "--version", "-v", "version":
		fmt.Println("hpt-helper", version)
	case "--help", "-h", "help":
		fmt.Print(usage)
	case "scan":
		return cmdScan()
	case "query":
		return cmdLookup("query", rest)
	case "complete":
		return cmdLookup("complete", rest)
	case "ignore":
		return cmdIgnore(rest)
	case "commands":
		return cmdCommands()
	case "run": // what the shell function calls
		return cmdRun(rest)
	case "tab": // inside a tab opened for "hpt COMMAND A B"
		return cmdTab(rest)
	case "watch":
		return cmdWatch()
	case "status":
		return cmdStatus()
	case "paths": // used by the installers to find the data and settings folders
		fmt.Println("data " + config.DataDir())
		fmt.Println("settings " + config.SettingsDir())
	case "address": // used by the PowerShell predictor to find the named pipe
		fmt.Println(ipc.Address())
	case "init":
		return cmdInit(rest)
	case "service":
		return cmdService(rest)
	case "--uninstall", "uninstall":
		return cmdUninstall(rest)
	default:
		return fmt.Errorf("unknown command %q (try --help)", args[0])
	}
	return nil
}

// lookupFlags holds the flags shared by query and complete.
type lookupFlags struct {
	limit int
	all   bool
	text  string
}

func parseLookup(verb string, args []string) (lookupFlags, error) {
	f := lookupFlags{limit: 50}
	if verb == "complete" {
		f.limit = 200
	}
	for i := 0; i < len(args); i++ {
		switch a := args[i]; {
		case a == "--all":
			f.all = true
		case a == "--limit" && i+1 < len(args):
			i++
			n, err := strconv.Atoi(args[i])
			if err != nil {
				return f, fmt.Errorf("--limit needs a number")
			}
			f.limit = n
		case strings.HasPrefix(a, "--") && f.text == "":
			return f, fmt.Errorf("unknown flag %s", a)
		default:
			f.text = a
		}
	}
	if verb == "query" && f.text == "" {
		return f, fmt.Errorf("query needs a NAME")
	}
	return f, nil
}
