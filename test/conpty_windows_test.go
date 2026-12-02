package test

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

// console runs a program on a real Windows pseudo console and returns what a
// terminal would see, with a way to type into it.
type console struct {
	t       *testing.T
	in      *os.File
	mu      sync.Mutex
	seen    strings.Builder
	hpc     windows.Handle
	process windows.Handle
}

func startConsole(t *testing.T, env []string, argv ...string) *console {
	t.Helper()
	check := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	var inRead, inWrite, outRead, outWrite windows.Handle
	check(windows.CreatePipe(&inRead, &inWrite, nil, 0))
	check(windows.CreatePipe(&outRead, &outWrite, nil, 0))
	c := &console{t: t}
	if err := windows.CreatePseudoConsole(windows.Coord{X: 120, Y: 20}, inRead, outWrite, 0, &c.hpc); err != nil {
		t.Skip("no pseudo console on this Windows:", err)
	}
	windows.CloseHandle(inRead)
	windows.CloseHandle(outWrite)
	attrs, err := windows.NewProcThreadAttributeList(1)
	check(err)
	check(attrs.Update(windows.PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, *(*unsafe.Pointer)(unsafe.Pointer(&c.hpc)), unsafe.Sizeof(c.hpc)))
	si := &windows.StartupInfoEx{ProcThreadAttributeList: attrs.List()}
	si.Cb = uint32(unsafe.Sizeof(*si))
	si.Flags = windows.STARTF_USESTDHANDLES // none given: use the pseudo console's, not the test's pipes

	var line []string
	for _, a := range argv {
		line = append(line, windows.EscapeArg(a))
	}
	var block []uint16
	for _, v := range env {
		u, err := windows.UTF16FromString(v)
		check(err)
		block = append(block, u...)
	}
	block = append(block, 0)
	cmdline, err := windows.UTF16PtrFromString(strings.Join(line, " "))
	check(err)
	var pi windows.ProcessInformation
	check(windows.CreateProcess(nil, cmdline, nil, nil, false,
		windows.EXTENDED_STARTUPINFO_PRESENT|windows.CREATE_UNICODE_ENVIRONMENT, &block[0], nil, &si.StartupInfo, &pi))
	windows.CloseHandle(pi.Thread)
	c.process = pi.Process
	c.in = os.NewFile(uintptr(inWrite), "conin")
	out := os.NewFile(uintptr(outRead), "conout")
	go func() {
		buf := make([]byte, 4096)
		for {
			n, err := out.Read(buf)
			c.mu.Lock()
			c.seen.Write(buf[:n])
			c.mu.Unlock()
			if err != nil {
				return
			}
		}
	}()
	t.Cleanup(func() {
		windows.TerminateProcess(c.process, 99)
		windows.CloseHandle(c.process)
		windows.ClosePseudoConsole(c.hpc)
		c.in.Close()
		attrs.Delete()
	})
	return c
}

func (c *console) screen() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.seen.String()
}

func (c *console) waitFor(text string) {
	c.t.Helper()
	for deadline := time.Now().Add(10 * time.Second); !strings.Contains(c.screen(), text); {
		if time.Now().After(deadline) {
			c.t.Fatalf("never saw %q in %q", text, c.screen())
		}
		time.Sleep(20 * time.Millisecond)
	}
}

func (c *console) typeKeys(s string) {
	c.t.Helper()
	if _, err := c.in.WriteString(s); err != nil {
		c.t.Fatal(err)
	}
}

func (c *console) exitCode() uint32 {
	c.t.Helper()
	if ev, _ := windows.WaitForSingleObject(c.process, 10_000); ev != windows.WAIT_OBJECT_0 {
		c.t.Fatalf("still running; screen: %q", c.screen())
	}
	var code uint32
	windows.GetExitCodeProcess(c.process, &code)
	return code
}

func TestWindowsConsolePicker(t *testing.T) {
	helper := buildHelper(t)
	root := t.TempDir()
	for _, d := range []string{"a/gamma", "b/gamma"} {
		os.MkdirAll(filepath.Join(root, d), 0o755)
	}
	for i := 1; i <= 12; i++ {
		os.MkdirAll(filepath.Join(root, "many", fmt.Sprintf("m%02d", i), "delta"), 0o755)
	}
	env := append(os.Environ(), "HPT_DATA_DIR="+shortDir(t), "HPT_CONFIG_DIR="+t.TempDir(), "HPT_ROOTS="+root, "TERM=")
	scan := exec.Command(helper, "scan")
	scan.Env = env
	if out, err := scan.CombinedOutput(); err != nil {
		t.Fatalf("scan: %v %s", err, out)
	}
	a, b := filepath.Join(root, "a", "gamma"), filepath.Join(root, "b", "gamma")
	for _, c := range []struct{ name, target, keys, want string }{
		{"Enter takes the highlighted row", "gamma", "\r", a},
		{"Down arrow", "gamma", "\x1b[B\r", b},
		{"Down then Up", "gamma", "\x1b[B\x1b[A\r", a},
		{"j", "gamma", "j\r", b},
		{"number key", "gamma", "2\r", b},
		{"number past 9", "delta", "12\r", filepath.Join(root, "many", "m12", "delta")},
		{"mouse wheel", "gamma", "\x1b[<65;5;3M\r", b},
		{"left click on a row", "gamma", "\x1b[<0;5;3M\x1b[<0;5;3m", b},
		{"Esc cancels", "gamma", "\x1b", ""},
		{"q cancels", "gamma", "q", ""},
		{"Ctrl-C cancels", "gamma", "\x03", ""},
	} {
		t.Run(c.name, func(t *testing.T) {
			cdFile := filepath.Join(t.TempDir(), "cd")
			os.WriteFile(cdFile, nil, 0o600)
			term := startConsole(t, env, helper, "run", "--cd-file", cdFile, "--tty", "1", c.target)
			term.waitFor("Esc or q")
			term.typeKeys(c.keys)
			code := term.exitCode()
			got, _ := os.ReadFile(cdFile)
			if strings.TrimSpace(string(got)) != c.want || (code == 0) != (c.want != "") {
				t.Errorf("exit %d, folder %q, want %q; screen %q", code, got, c.want, term.screen())
			}
		})
	}
}

// The same picker, driven from inside each Windows shell through its hpt function.
func TestWindowsShellsInAConsole(t *testing.T) {
	helper := buildHelper(t)
	root := shortDir(t)
	for _, d := range []string{"a/gamma", "b/gamma", "plain"} {
		os.MkdirAll(filepath.Join(root, d), 0o755)
	}
	env := append(os.Environ(), "HPT_HELPER="+helper, "HPT_DATA_DIR="+shortDir(t), "HPT_CONFIG_DIR="+t.TempDir(), "HPT_ROOTS="+root, "TERM=")
	scan := exec.Command(helper, "scan")
	scan.Env = env
	if out, err := scan.CombinedOutput(); err != nil {
		t.Fatalf("scan: %v %s", err, out)
	}
	repo, _ := filepath.Abs("..")
	ps := func(out string) []string {
		return []string{"-NoProfile", "-ExecutionPolicy", "Bypass", "-Command",
			". '" + filepath.Join(repo, "shell", "hpt.ps1") + "'; hpt gamma; (Get-Location).ProviderPath | Set-Content -Encoding utf8 -LiteralPath '" + out + "'"}
	}
	bash := func(out string) []string {
		return []string{"--noprofile", "--norc", "-c",
			". '" + filepath.ToSlash(filepath.Join(repo, "shell", "hpt.sh")) + "'; hpt gamma; pwd -W > '" + filepath.ToSlash(out) + "'"}
	}
	gitBash := ""
	if git, err := exec.LookPath("git"); err == nil { // not LookPath("bash"): that can be WSL
		for dir := filepath.Dir(git); dir != filepath.Dir(dir) && gitBash == ""; dir = filepath.Dir(dir) {
			if _, err := os.Stat(filepath.Join(dir, "git-bash.exe")); err == nil {
				gitBash = filepath.Join(dir, "bin", "bash.exe")
			}
		}
	}
	pwsh, _ := exec.LookPath("pwsh")
	powershell, _ := exec.LookPath("powershell")
	for _, shell := range []struct {
		name, exe string
		args      func(string) []string
	}{{"PowerShell 7", pwsh, ps}, {"PowerShell 5.1", powershell, ps}, {"Git Bash", gitBash, bash}} {
		for _, c := range []struct{ name, keys, want string }{
			{"arrows", "\x1b[B\r", "b"},
			{"mouse click", "\x1b[<0;5;3M\x1b[<0;5;3m", "b"},
			{"Esc", "\x1b", "plain"},
		} {
			t.Run(shell.name+"/"+c.name, func(t *testing.T) {
				if _, err := os.Stat(shell.exe); err != nil {
					t.Skip("not installed")
				}
				out := filepath.Join(t.TempDir(), "here")
				t.Chdir(filepath.Join(root, "plain"))
				term := startConsole(t, env, append([]string{shell.exe}, shell.args(out)...)...)
				term.waitFor("Esc or q")
				term.typeKeys(c.keys)
				term.exitCode()
				here, _ := os.ReadFile(out)
				got, err1 := os.Stat(strings.TrimSpace(strings.TrimPrefix(string(here), string(rune(0xfeff)))))
				want, err2 := os.Stat(filepath.Join(root, c.want, map[bool]string{true: "gamma", false: ""}[c.want != "plain"]))
				if err1 != nil || err2 != nil || !os.SameFile(got, want) {
					t.Errorf("shell ended in %q, want %s; screen %q", here, c.want, term.screen())
				}
			})
		}
	}
}
