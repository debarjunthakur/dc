//go:build windows

package ipc

import (
	"fmt"
	"hash/fnv"
	"net"
	"time"

	"github.com/Microsoft/go-winio"
	"github.com/debarjunthakur/dc/internal/config"
)

// Address is the named pipe name. It is derived from the data dir so each
// user (and each test sandbox) gets its own pipe.
func Address() string {
	h := fnv.New32a()
	h.Write([]byte(config.DataDir()))
	return fmt.Sprintf(`\\.\pipe\dc-%08x`, h.Sum32())
}

func dial(timeout time.Duration) (net.Conn, error) {
	return winio.DialPipe(Address(), &timeout)
}

func listen() (net.Listener, error) {
	return winio.ListenPipe(Address(), nil)
}
