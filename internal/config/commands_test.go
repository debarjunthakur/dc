package config

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// This is the gate for contributions to _.json.
func TestBuiltinCommandsFileIsValid(t *testing.T) {
	list, err := builtinCommands()
	if err != nil {
		t.Fatal(err)
	}
	name := regexp.MustCompile(`^[a-z0-9][a-z0-9-]*$`)
	program := regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._+-]*$`) // a bare name found on PATH
	arg := regexp.MustCompile(`^[A-Za-z0-9._=:,@+-]+$`)            // no quotes, paths or shell syntax
	banned := map[string]bool{"sh": true, "bash": true, "zsh": true, "cmd": true, "powershell": true, "pwsh": true,
		"sudo": true, "doas": true, "rm": true, "curl": true, "wget": true}
	reserved := map[string]bool{"cd": true, "ignore": true}
	seen := map[string]bool{}
	for _, c := range list {
		if !name.MatchString(c.Name) || reserved[c.Name] {
			t.Errorf("%q: name must be lowercase letters, digits or -, and not cd or ignore", c.Name)
		}
		if seen[c.Name] {
			t.Errorf("%q is listed twice", c.Name)
		}
		seen[c.Name] = true
		words := strings.Split(c.Run, " ")
		if !program.MatchString(words[0]) || banned[strings.ToLower(words[0])] {
			t.Errorf("%q: run must start with the tool's own program name, got %q", c.Name, c.Run)
		}
		for _, w := range words[1:] {
			if !arg.MatchString(w) {
				t.Errorf("%q: argument %q is not a plain word (single spaces only)", c.Name, w)
			}
		}
		if strings.TrimSpace(c.About) == "" || strings.ContainsAny(c.About, "\t\r\n") {
			t.Errorf("%q: about must be one non-empty line", c.Name)
		}
	}
	for _, n := range []string{"code", "nano", "vi", "claude", "opencode", "codex", "agy"} {
		if !seen[n] {
			t.Errorf("built-in command %q is missing", n)
		}
	}
}

func TestCommandsFileOverridesAndAdds(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HPT_CONFIG_DIR", dir)
	// a byte-order mark, as Windows PowerShell writes it
	os.WriteFile(filepath.Join(dir, "commands"), []byte("\ufeffidea\r\n# note\nnano=-l\nclaude=\nsubl = -n  .\n"), 0o644)
	list, err := Commands()
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]string{}
	for _, c := range list {
		got[c.Name] = c.Run
	}
	for name, want := range map[string]string{"idea": "idea .", "nano": "nano -l", "claude": "claude", "subl": "subl -n .", "code": "code ."} {
		if got[name] != want {
			t.Errorf("%s runs %q, want %q", name, got[name], want)
		}
	}
	if len(got) != len(list) {
		t.Errorf("a command is listed twice: %v", list)
	}
}
