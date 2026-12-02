package config

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRootsPrecedence(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HPT_CONFIG_DIR", dir)
	t.Setenv("HPT_ROOTS", "")
	if got := Roots(); len(got) != 1 || got[0] != Home() {
		t.Fatalf("default should be the home folder, got %v", got)
	}
	a, b := filepath.Join(dir, "a"), filepath.Join(dir, "b")
	os.WriteFile(filepath.Join(dir, "roots"), []byte("# my projects\n"+a+"   # trailing comment\n\n"+b+"\n"), 0o644)
	if got := Roots(); len(got) != 2 || got[0] != a || got[1] != b {
		t.Fatalf("roots file: %v", got)
	}
	t.Setenv("HPT_ROOTS", a+string(os.PathListSeparator)+b+string(os.PathListSeparator)+"~/x")
	got := Roots()
	if len(got) != 3 || got[2] != filepath.Join(Home(), "x") {
		t.Fatalf("HPT_ROOTS must override the file and expand ~: %v", got)
	}
}

func TestExcludesIncludeDefaultsAndUserNames(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HPT_CONFIG_DIR", dir)
	os.WriteFile(filepath.Join(dir, "exclude"), []byte("Backups\n"), 0o644)
	ex := Excludes()
	for _, n := range []string{"node_modules", ".git", ".cache", ".npm", ".trash", "dist", "target", "backups"} {
		if !ex[n] {
			t.Errorf("%q should be excluded", n)
		}
	}
}

func TestDataDirIsPerPlatformAndOverridable(t *testing.T) {
	t.Setenv("HPT_DATA_DIR", "")
	t.Setenv("XDG_CONFIG_HOME", "/xdg")
	if d := DataDir(); !strings.HasSuffix(d, "hpt") {
		t.Fatalf("data dir %q should end in hpt", d)
	}
	t.Setenv("HPT_DATA_DIR", "/override")
	if DataDir() != "/override" {
		t.Fatal("HPT_DATA_DIR must win")
	}
}
