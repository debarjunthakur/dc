package launch

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"testing"
)

// The test binary stands in for a tool: it records its folder and arguments, then exits.
func TestMain(m *testing.M) {
	if out := os.Getenv("HPT_TEST_CHILD"); out != "" {
		wd, _ := os.Getwd()
		flags := os.O_CREATE | os.O_WRONLY | os.O_TRUNC
		if os.Getenv("HPT_TEST_APPEND") != "" {
			flags = os.O_CREATE | os.O_WRONLY | os.O_APPEND
		}
		f, _ := os.OpenFile(out, flags, 0o644)
		f.WriteString(wd + "|" + strings.Join(os.Args[1:], ",") + "\n")
		f.Close()
		code, _ := strconv.Atoi(os.Getenv("HPT_TEST_EXIT"))
		os.Exit(code)
	}
	os.Exit(m.Run())
}

func TestRunStartsTheToolInTheFolder(t *testing.T) {
	self, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	dir, _ := filepath.EvalSymlinks(t.TempDir())
	dir = filepath.Join(dir, "a b & ünïcode;%x")
	os.Mkdir(dir, 0o755)
	out := filepath.Join(t.TempDir(), "out")
	t.Setenv("HPT_TEST_CHILD", out)
	t.Setenv("HPT_TEST_EXIT", "7")

	code, err := Run(dir, []string{self, "one", "two three"})
	if err != nil || code != 7 {
		t.Fatalf("code %d, err %v", code, err)
	}
	b, _ := os.ReadFile(out)
	wd, args, _ := strings.Cut(strings.TrimSpace(string(b)), "|")
	a, _ := os.Stat(wd)
	d, _ := os.Stat(dir)
	if !os.SameFile(a, d) || args != "one,two three" {
		t.Errorf("tool saw %q", b)
	}
}

func TestRunMissingProgram(t *testing.T) {
	code, err := Run(t.TempDir(), []string{"hpt-no-such-program"})
	if err == nil || code != 127 {
		t.Fatalf("code %d, err %v", code, err)
	}
}

// In Git Bash a tool is whatever bash would run, which may be an extension-less
// script in front of a Windows program of the same name.
func TestGitBashRunsWhatTheShellWould(t *testing.T) {
	if runtime.GOOS != "windows" {
		t.Skip("Git Bash is a Windows matter")
	}
	if _, err := exec.LookPath("sh"); err != nil {
		t.Skip("no sh on PATH")
	}
	bin := t.TempDir()
	out := filepath.Join(bin, "out")
	os.WriteFile(filepath.Join(bin, "hpt-tool"), []byte("#!/bin/sh\necho \"script $*\" > '"+filepath.ToSlash(out)+"'\n"), 0o755)
	os.WriteFile(filepath.Join(bin, "hpt-tool.cmd"), []byte("@echo cmd> \""+out+"\"\r\n"), 0o755)
	t.Setenv("PATH", bin+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("MSYSTEM", "MINGW64")
	if code, err := Run(bin, []string{"hpt-tool", "a b"}); err != nil || code != 0 {
		t.Fatalf("code %d, err %v", code, err)
	}
	if b, _ := os.ReadFile(out); strings.TrimSpace(string(b)) != "script a b" {
		t.Errorf("ran %q", b)
	}
}

// PowerShell users may keep a tool as a .ps1 script on PATH.
func TestRunsPowerShellScriptOnPath(t *testing.T) {
	if runtime.GOOS != "windows" {
		t.Skip("Windows only")
	}
	bin := t.TempDir()
	out := filepath.Join(bin, "out")
	os.WriteFile(filepath.Join(bin, "hpt-ps-tool.ps1"), []byte("Set-Content -LiteralPath '"+out+"' \"ps1 $args\"\n"), 0o644)
	t.Setenv("PATH", bin+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("MSYSTEM", "")
	if code, err := Run(bin, []string{"hpt-ps-tool", "x"}); err != nil || code != 0 {
		t.Fatalf("code %d, err %v", code, err)
	}
	if b, _ := os.ReadFile(out); strings.TrimSpace(string(b)) != "ps1 x" {
		t.Errorf("ran %q", b)
	}
}
