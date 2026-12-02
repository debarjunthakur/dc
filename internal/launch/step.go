package launch

import (
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

func lookPath(program string) (string, error) { return exec.LookPath(program) }

// parents are the names of the processes above this one (Linux only: XFCE
// Terminal sets no variable of its own).
func parents() []string {
	var out []string
	for pid, i := os.Getppid(), 0; pid > 1 && i < 20; i++ {
		b, err := os.ReadFile(filepath.Join("/proc", strconv.Itoa(pid), "stat"))
		if err != nil {
			break
		}
		// "pid (name) state ppid ..."; the name may hold spaces and brackets
		s := string(b)
		open, end := strings.IndexByte(s, '('), strings.LastIndexByte(s, ')')
		if open < 0 || end < open {
			break
		}
		out = append(out, s[open+1:end])
		fields := strings.Fields(s[end+1:])
		if len(fields) < 2 {
			break
		}
		pid, _ = strconv.Atoi(fields[1])
	}
	return out
}

// RunStep runs one step of a strategy. An error means this way does not work here.
func RunStep(s Step) error {
	cmd := exec.Command(s.Argv[0], s.Argv[1:]...)
	switch s.How {
	case Attach:
		cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
		signals := make(chan os.Signal, 1)
		signal.Notify(signals, os.Interrupt, syscall.SIGQUIT)
		defer signal.Stop(signals)
		return cmd.Run()
	case Console:
		newConsole(cmd)
		return cmd.Start()
	case Detach:
		detach(cmd)
		if err := cmd.Start(); err != nil {
			return err
		}
		ended := make(chan error, 1)
		go func() { ended <- cmd.Wait() }()
		select { // a terminal that refuses does so at once; one that works stays open
		case err := <-ended:
			return err
		case <-time.After(300 * time.Millisecond):
			return nil
		}
	}
	cmd.WaitDelay = 2 * time.Second // do not hang on a server it left holding the pipes
	if out, err := cmd.CombinedOutput(); err != nil && err != exec.ErrWaitDelay {
		return fmt.Errorf("%s: %v: %s", s.Argv[0], err, strings.TrimSpace(string(out)))
	}
	return nil
}
