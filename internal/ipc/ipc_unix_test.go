//go:build !windows

package ipc

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestListenSocketPermissionsAndStaleCleanup(t *testing.T) {
	withTempDataDir(t)
	sock := Address()

	// Create a stale file at the socket path to verify Listen removes it when no watcher answers.
	if err := os.WriteFile(sock, []byte("stale"), 0o644); err != nil {
		t.Fatalf("WriteFile stale: %v", err)
	}

	l, err := Listen()
	if err != nil {
		t.Fatalf("Listen with stale socket: %v", err)
	}
	defer l.Close()

	info, err := os.Stat(sock)
	if err != nil {
		t.Fatalf("Stat socket: %v", err)
	}
	if perm := info.Mode().Perm(); perm != 0o600 {
		t.Fatalf("socket permissions = %#o, want 0600", perm)
	}
}

func TestListenRejectsTooLongSocketPath(t *testing.T) {
	dir := withTempDataDir(t)
	longDir := filepath.Join(dir, strings.Repeat("a", 100))
	t.Setenv("HPT_DATA_DIR", longDir)

	l, err := Listen()
	if err == nil {
		l.Close()
		t.Fatal("Listen() with long socket path succeeded, want error")
	}
	if !strings.Contains(err.Error(), "socket path too long") {
		t.Fatalf("Listen() err = %v, want socket path too long error", err)
	}
}
