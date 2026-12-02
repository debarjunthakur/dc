package main

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/ipc"
	"github.com/debarjunthakur/hpt/internal/service"
	"github.com/debarjunthakur/hpt/shell"
)

func cmdInit(args []string) error {
	if len(args) != 1 {
		return fmt.Errorf("usage: hpt-helper init bash|zsh|fish|powershell")
	}
	script, err := shell.Script(args[0])
	if err != nil {
		return err
	}
	fmt.Print(script)
	return nil
}

func cmdService(args []string) error {
	if len(args) != 1 {
		return fmt.Errorf("usage: hpt-helper service install|remove|restart|stop|status")
	}
	switch args[0] {
	case "install":
		exe, err := watcherExe()
		if err != nil {
			return err
		}
		if err := service.Install(exe); err != nil {
			return fmt.Errorf("%w\n(no admin rights are needed; you can still run `hpt-helper watch` by hand, or use `hpt-helper scan` after adding folders)", err)
		}
		fmt.Println("installed:", service.Describe())
	case "remove":
		return service.Remove()
	case "restart":
		return service.Restart()
	case "stop": // stops a running watcher without touching the service definition
		return stopWatcher()
	case "status":
		fmt.Printf("service installed: %t\nwatcher answering: %t\n", service.Installed(), ipc.Running())
	default:
		return fmt.Errorf("unknown service command %q", args[0])
	}
	return nil
}

// watcherExe is the binary the service runs. On Windows that is the console-less
// hpt-watcher.exe next to hpt-helper.exe, so no window flashes at logon.
func watcherExe() (string, error) {
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	if runtime.GOOS == "windows" {
		if w := filepath.Join(filepath.Dir(exe), "hpt-watcher.exe"); fileExists(w) {
			return w, nil
		}
	}
	return filepath.EvalSymlinks(exe)
}

func stopWatcher() error {
	if !ipc.Running() {
		return nil
	}
	ipc.Request("stop", "")
	for i := 0; i < 50 && ipc.Running(); i++ {
		time.Sleep(100 * time.Millisecond)
	}
	if ipc.Running() {
		return fmt.Errorf("the watcher did not stop; try again")
	}
	return nil
}

func fileExists(p string) bool { _, err := os.Stat(p); return err == nil }

// ownedFiles are the files hpt created in its data dir; settings files are never touched.
func ownedFiles() []string {
	var out []string
	for _, n := range []string{"index.hpt", "index.hpt.tmp", "recent", "watcher.log", "hpt.sock", "hpt.sh", "hpt.fish", "hpt.ps1"} {
		if p := filepath.Join(config.DataDir(), n); fileExists(p) {
			out = append(out, p)
		}
	}
	return out
}

// cmdUninstall removes the service, cache, log and shell integration files after confirming.
// Profile lines and the binary are removed by the installer's --uninstall.
func cmdUninstall(args []string) error {
	yes := len(args) > 0 && args[0] == "--yes"
	fmt.Println("This will remove:")
	fmt.Println("  - the background watcher:", service.Describe())
	for _, f := range ownedFiles() {
		fmt.Println("  -", f)
	}
	fmt.Println("Kept: your roots/exclude/commands/defaults files in", config.SettingsDir())
	if !yes && !confirm("Continue? [y/N] ") {
		fmt.Println("Nothing changed.")
		return nil
	}
	stopWatcher()
	if err := service.Remove(); err != nil {
		return err
	}
	for _, f := range ownedFiles() {
		if err := os.Remove(f); err != nil {
			return err
		}
	}
	fmt.Println("Removed. To finish, run the installer with --uninstall (profile lines and the hpt-helper binary).")
	return nil
}

// confirm asks a yes/no question on the terminal, reading /dev/tty (or CONIN$) so it works when stdin is piped.
func confirm(question string) bool {
	tty := "/dev/tty"
	if runtime.GOOS == "windows" {
		tty = "CONIN$"
	}
	in, err := os.Open(tty)
	if err != nil {
		return false // no terminal: never delete without an answer
	}
	defer in.Close()
	fmt.Print(question)
	line, _ := bufio.NewReader(in).ReadString('\n')
	return strings.HasPrefix(strings.ToLower(strings.TrimSpace(line)), "y")
}
