// Package launch starts tools inside folders.
package launch

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
)

// Run runs argv inside dir as a child process on this terminal and returns its exit
// code. Ctrl-C belongs to the tool: we stay alive until it ends. A program that
// cannot be started gives 127 and an error.
func Run(dir string, argv []string) (int, error) {
	cmd, err := command(dir, argv)
	if err != nil {
		return 127, err
	}

	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
	// Notify rather than Ignore: an ignored signal would be inherited by the tool.
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, os.Interrupt, syscall.SIGQUIT)
	defer signal.Stop(signals)

	err = cmd.Run()
	var exit *exec.ExitError
	switch {
	case err == nil:
		return 0, nil
	case errors.As(err, &exit):
		if ws, ok := exit.Sys().(syscall.WaitStatus); ok && ws.Signaled() {
			return 128 + int(ws.Signal()), nil // as shells report it
		}
		return exit.ExitCode(), nil
	}
	return 127, err
}

// Git Bash: start where the shell is, as the shell spells it, cd from there like the shell
// would (so a script sees /tmp/x, not /c/.../Temp/x), then become the tool.
const msysRun = `[ -z "$PWD" ] || cd -- "$(cygpath -u -- "$PWD" 2>/dev/null)" 2>/dev/null
cd -- "$1" 2>/dev/null || cd -- "$(cygpath -u -- "$2" 2>/dev/null || printf %s "$2")" || exit 126
shift 2; exec "$0" "$@"`

// relative is dir as seen from the current folder, with short and long spellings
// (TAGORE~1) made alike first; dir itself when there is no relative path.
func relative(dir string) string {
	long := func(p string) string {
		if r, err := filepath.EvalSymlinks(p); err == nil {
			return r
		}
		return p
	}
	wd, err := os.Getwd()
	if err != nil {
		return dir
	}
	rel, err := filepath.Rel(long(wd), long(dir))
	if err != nil {
		return dir
	}
	return rel
}

// Available reports whether the shell could start program.
func Available(program string) bool {
	_, err := command(".", []string{program})
	return err == nil
}

// command finds the program the way the user's shell would.
func command(dir string, argv []string) (*exec.Cmd, error) {
	missing := fmt.Errorf("%s is not installed or not on your PATH", argv[0])
	windows := runtime.GOOS == "windows"
	// Git Bash runs scripts without an extension (vi is one, and so are many wrappers),
	// ahead of a Windows program of the same name further down PATH: ask its sh first.
	if windows && os.Getenv("MSYSTEM") != "" && !strings.ContainsAny(argv[0], `/\`) {
		if sh, err := exec.LookPath("sh"); err == nil && exec.Command(sh, "-c", `command -v -- "$0" >/dev/null`, argv[0]).Run() == nil {
			return exec.Command(sh, append([]string{"-c", msysRun, argv[0], filepath.ToSlash(relative(dir)), dir}, argv[1:]...)...), nil
		}
	}
	in := func(cmd *exec.Cmd) *exec.Cmd { cmd.Dir = dir; return cmd }
	if path, err := exec.LookPath(argv[0]); err == nil {
		return in(exec.Command(path, argv[1:]...)), nil
	}
	if windows { // PowerShell users may keep a tool as a script on PATH
		if script, err := exec.LookPath(argv[0] + ".ps1"); err == nil {
			for _, shell := range []string{"pwsh", "powershell"} {
				if ps, err := exec.LookPath(shell); err == nil {
					return in(exec.Command(ps, append([]string{"-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script}, argv[1:]...)...)), nil
				}
			}
		}
	}
	return nil, missing
}
