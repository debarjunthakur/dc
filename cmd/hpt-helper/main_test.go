package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/index"
)

func setupTestEnv(t *testing.T) (dataDir, cfgDir, rootDir string) {
	t.Helper()
	base := t.TempDir()
	dataDir = filepath.Join(base, "data")
	cfgDir = filepath.Join(base, "config")
	rootDir = filepath.Join(base, "roots")
	for _, d := range []string{dataDir, cfgDir, rootDir} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("HPT_DATA_DIR", dataDir)
	t.Setenv("HPT_CONFIG_DIR", cfgDir)
	t.Setenv("HPT_ROOTS", rootDir)
	return dataDir, cfgDir, rootDir
}

func TestParseLookup(t *testing.T) {
	cases := []struct {
		name    string
		verb    string
		args    []string
		want    lookupFlags
		wantErr string
	}{
		{
			name: "query defaults",
			verb: "query",
			args: []string{"api"},
			want: lookupFlags{limit: 50, text: "api"},
		},
		{
			name: "complete defaults without prefix",
			verb: "complete",
			args: nil,
			want: lookupFlags{limit: 200},
		},
		{
			name: "all and limit",
			verb: "query",
			args: []string{"--all", "--limit", "12", "web"},
			want: lookupFlags{limit: 12, all: true, text: "web"},
		},
		{
			name:    "invalid limit",
			verb:    "query",
			args:    []string{"--limit", "nope", "api"},
			wantErr: "--limit needs a number",
		},
		{
			name:    "unknown flag",
			verb:    "query",
			args:    []string{"--bogus", "api"},
			wantErr: "unknown flag --bogus",
		},
		{
			name:    "query missing name",
			verb:    "query",
			args:    []string{"--all"},
			wantErr: "query needs a NAME",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := parseLookup(tc.verb, tc.args)
			if tc.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), tc.wantErr) {
					t.Fatalf("parseLookup() err = %v, want substring %q", err, tc.wantErr)
				}
				return
			}
			if err != nil {
				t.Fatalf("parseLookup() unexpected err = %v", err)
			}
			if got != tc.want {
				t.Fatalf("parseLookup() = %+v, want %+v", got, tc.want)
			}
		})
	}
}

func TestRunDispatch(t *testing.T) {
	setupTestEnv(t)

	for _, args := range [][]string{
		nil,
		{"--help"},
		{"-h"},
		{"help"},
		{"--version"},
		{"-v"},
		{"version"},
		{"paths"},
		{"address"},
		{"commands"},
		{"init", "bash"},
		{"init", "zsh"},
		{"init", "fish"},
		{"init", "powershell"},
	} {
		if err := run(args); err != nil {
			t.Errorf("run(%v) unexpected error: %v", args, err)
		}
	}

	if err := run([]string{"does-not-exist"}); err == nil || !strings.Contains(err.Error(), "unknown command") {
		t.Fatalf("run(unknown) err = %v, want unknown command", err)
	}
	if err := run([]string{"init"}); err == nil {
		t.Fatal("run(init) without shell succeeded, want error")
	}
	if err := run([]string{"init", "tcsh"}); err == nil {
		t.Fatal("run(init tcsh) succeeded, want error")
	}
}

func TestCmdScanAndLookupCache(t *testing.T) {
	_, _, rootDir := setupTestEnv(t)

	for _, rel := range []string{"api", "api-gateway", "web"} {
		if err := os.MkdirAll(filepath.Join(rootDir, rel), 0o755); err != nil {
			t.Fatal(err)
		}
	}

	if err := cmdScan(); err != nil {
		t.Fatalf("cmdScan: %v", err)
	}

	got := lookupCache("query", lookupFlags{limit: 10, text: "api"})
	if len(got) != 1 || got[0] != filepath.Join(rootDir, "api") {
		t.Fatalf("lookupCache(query api) = %v, want [%s]", got, filepath.Join(rootDir, "api"))
	}

	gotAll := lookupCache("query", lookupFlags{limit: 10, all: true, text: "api"})
	if len(gotAll) != 2 {
		t.Fatalf("lookupCache(query --all api) = %v, want 2 matches", gotAll)
	}

	comp := lookupCache("complete", lookupFlags{limit: 10, text: "ap"})
	if len(comp) != 2 {
		t.Fatalf("lookupCache(complete ap) = %v, want 2 matches", comp)
	}
}

func TestCmdIgnoreValidationAndPrune(t *testing.T) {
	_, cfgDir, rootDir := setupTestEnv(t)

	if err := cmdIgnore(nil); err == nil {
		t.Fatal("cmdIgnore(nil) succeeded, want usage error")
	}

	for _, bad := range []string{"", ".", "..", "a/b", `a\b`, "#comment", "foo #bar", " leading"} {
		if err := cmdIgnore([]string{bad}); err == nil {
			t.Errorf("cmdIgnore(%q) succeeded, want validation error", bad)
		}
	}

	// Pre-populate exclude without trailing newline and with an existing entry.
	exFile := filepath.Join(cfgDir, "exclude")
	if err := os.WriteFile(exFile, []byte("custom-one"), 0o644); err != nil {
		t.Fatal(err)
	}

	for _, rel := range []string{"keep", "scratch", filepath.Join("keep", "scratch")} {
		if err := os.MkdirAll(filepath.Join(rootDir, rel), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if err := cmdScan(); err != nil {
		t.Fatalf("cmdScan: %v", err)
	}

	if err := cmdIgnore([]string{"scratch", "CUSTOM-ONE"}); err != nil {
		t.Fatalf("cmdIgnore: %v", err)
	}

	raw, err := os.ReadFile(exFile)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(string(raw)), "\n")
	if len(lines) != 2 || lines[0] != "custom-one" || lines[1] != "scratch" {
		t.Fatalf("exclude file lines = %q, want [custom-one scratch]", lines)
	}

	ix, err := index.Load(config.CachePath())
	if err != nil {
		t.Fatalf("index.Load: %v", err)
	}
	for _, e := range ix.Entries {
		if filepath.Base(e.Path) == "scratch" {
			t.Fatalf("scratch folder %q still present in cache after ignore", e.Path)
		}
	}
}
