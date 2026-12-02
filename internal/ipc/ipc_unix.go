//go:build !windows

package ipc

import (
	"net"
	"os"
	"path/filepath"
	"time"

	"github.com/debarjunthakur/dc/internal/config"
)

// Address is the socket path.
func Address() string { return filepath.Join(config.DataDir(), "dc.sock") }

func dial(timeout time.Duration) (net.Conn, error) {
	return net.DialTimeout("unix", Address(), timeout)
}

func listen() (net.Listener, error) {
	addr := Address()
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
