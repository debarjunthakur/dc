//go:build !windows

package ipc

import (
	"fmt"
	"net"
	"os"
	"path/filepath"
	"time"

	"github.com/debarjunthakur/hpt/internal/config"
)

// Address is the socket path.
func Address() string { return filepath.Join(config.DataDir(), "hpt.sock") }

func dial(timeout time.Duration) (net.Conn, error) {
	return net.DialTimeout("unix", Address(), timeout)
}

func listen() (net.Listener, error) {
	addr := Address()
	if len(addr) > 100 { // sun_path is 104 bytes on macOS, 108 on Linux
		return nil, fmt.Errorf("socket path too long (%d bytes): %s; set HPT_DATA_DIR to a shorter folder", len(addr), addr)
	}
	if err := os.MkdirAll(filepath.Dir(addr), 0o700); err != nil {
		return nil, err
	}
	os.Remove(addr) // stale socket from a crashed watcher (Listen already checked nobody answers)
	l, err := net.Listen("unix", addr)
	if err != nil {
		return nil, err
	}
	os.Chmod(addr, 0o600)
	return l, nil
}
