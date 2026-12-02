//go:build !windows

package launch

import (
	"errors"
	"os/exec"
	"syscall"
)

// detach keeps a new window alive after this terminal closes.
func detach(cmd *exec.Cmd) { cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true} }

func newConsole(cmd *exec.Cmd) { cmd.Err = errors.New("consoles are a Windows thing") }

// UseConsole is only needed on Windows.
func UseConsole() error { return nil }
