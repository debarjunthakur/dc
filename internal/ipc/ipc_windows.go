//go:build windows

package ipc

import (
	"fmt"
	"hash/fnv"
	"net"
	"time"

	"github.com/Microsoft/go-winio"
	"github.com/debarjunthakur/hpt/internal/config"
)

// Address is the named pipe name. It is derived from the data dir so each
// user (and each test sandbox) gets its own pipe.
func Address() string {
	h := fnv.New32a()
	h.Write([]byte(config.DataDir()))
	return fmt.Sprintf(`\\.\pipe\hpt-%08x`, h.Sum32())
}

func dial(timeout time.Duration) (net.Conn, error) {
	return winio.DialPipe(Address(), &timeout)
}

func listen() (net.Listener, error) {
	// Only the owning user (and SYSTEM) may connect; the default ACL lets other users read the pipe.
	return winio.ListenPipe(Address(), &winio.PipeConfig{SecurityDescriptor: "D:P(A;;GA;;;OW)(A;;GA;;;SY)"})
}
