package test

import (
	"crypto/sha256"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// The installer's one question at a real console: Enter means yes, n changes
// nothing. Everything it could touch is redirected into temp folders.
func TestWindowsInstallerPrompt(t *testing.T) {
	powershell, err := exec.LookPath("powershell")
	if err != nil {
		t.Skip("no Windows PowerShell")
	}
	release := shortDir(t)
	exe := buildHelper(t)
	var sums strings.Builder
	for _, name := range []string{"hpt-helper_windows_amd64.exe", "hpt-watcher_windows_amd64.exe"} {
		b, err := os.ReadFile(exe)
		if err != nil {
			t.Fatal(err)
		}
		os.WriteFile(filepath.Join(release, name), b, 0o755)
		fmt.Fprintf(&sums, "%x  %s\n", sha256.Sum256(b), name)
	}
	os.WriteFile(filepath.Join(release, "checksums.txt"), []byte(sums.String()), 0o644)
	script, _ := filepath.Abs(filepath.Join("..", "install", "install.ps1"))

	for _, c := range []struct {
		name, keys string
		installs   bool
	}{{"Enter installs", "\r", true}, {"n changes nothing", "n\r", false}} {
		t.Run(c.name, func(t *testing.T) {
			box := shortDir(t)
			os.MkdirAll(filepath.Join(box, "home"), 0o755)
			installed := filepath.Join(box, "hpt", "hpt-helper.exe")
			env := append(os.Environ(),
				"PROCESSOR_ARCHITECTURE=AMD64",
				"HPT_BASE_URL=file:///"+filepath.ToSlash(release),
				"HPT_INSTALL_DIR="+filepath.Join(box, "hpt"), "HPT_DATA_DIR="+filepath.Join(box, "hpt"),
				"HPT_CONFIG_DIR="+filepath.Join(box, "config"), "HPT_ROOTS="+filepath.Join(box, "home"),
				"HPT_PROFILES="+filepath.Join(box, "profile.ps1"), "HPT_SKIP_PATH=1",
				"HPT_BASH_HOME="+filepath.Join(box, "home"),
				"DC_INSTALL_DIR="+filepath.Join(box, "olddc"), "DC_CONFIG_DIR="+filepath.Join(box, "oldconfig"))
			term := startConsole(t, env, powershell, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script, "-Auto", "-NoService")
			term.waitFor("Go ahead? [Y/n]")
			term.typeKeys(c.keys)
			term.exitCode()
			if _, err := os.Stat(installed); (err == nil) != c.installs {
				t.Errorf("installed = %t, want %t; screen %q", err == nil, c.installs, term.screen())
			}
		})
	}
}
