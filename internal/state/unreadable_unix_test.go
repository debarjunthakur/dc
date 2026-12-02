//go:build !windows

package state

import (
	"os"
	"path/filepath"
	"testing"
)

// A file that cannot be read must not be taken for an empty one and overwritten.
func TestUnreadableFileIsLeftAlone(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root reads anything")
	}
	file := filepath.Join(t.TempDir(), "defaults")
	if err := SetDefault(file, "code", "api", "/kept"); err != nil {
		t.Fatal(err)
	}
	os.Chmod(file, 0)
	if err := SetDefault(file, "code", "web", "/new"); err == nil {
		t.Error("writing over a file we cannot read must fail")
	}
	os.Chmod(file, 0o600)
	if got, _ := Default(file, "code", "api"); got != "/kept" {
		t.Errorf("the earlier choice was lost: %q", got)
	}
}
