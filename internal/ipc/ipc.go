// Package ipc connects the hpt-helper client to a running watcher.
// Unix: a Unix domain socket in the data dir. Windows: a named pipe.
// Protocol: one request line "verb<TAB>argument", reply lines, then close.
package ipc

import (
	"bufio"
	"errors"
	"net"
	"strings"
	"time"
)

// Handler answers one request with reply lines.
type Handler func(verb, arg string) []string

// ErrNoWatcher means nobody is listening.
var ErrNoWatcher = errors.New("watcher not running")

// Request sends one request and returns the reply lines.
func Request(verb, arg string) ([]string, error) {
	conn, err := dial(300 * time.Millisecond)
	if err != nil {
		return nil, ErrNoWatcher
	}
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(10 * time.Second))
	if _, err := conn.Write([]byte(verb + "\t" + arg + "\n")); err != nil {
		return nil, err
	}
	var lines []string
	sc := bufio.NewScanner(conn)
	sc.Buffer(make([]byte, 1<<16), 1<<20)
	for sc.Scan() {
		lines = append(lines, sc.Text())
	}
	return lines, sc.Err()
}

// Running reports whether a watcher answers on the socket.
func Running() bool {
	_, err := Request("ping", "")
	return err == nil
}

// Serve answers requests on l until it is closed.
func Serve(l net.Listener, h Handler) {
	for {
		conn, err := l.Accept()
		if err != nil {
			return
		}
		go serveOne(conn, h)
	}
}

func serveOne(conn net.Conn, h Handler) {
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(10 * time.Second))
	line, err := bufio.NewReader(conn).ReadString('\n')
	if err != nil {
		return
	}
	verb, arg, _ := strings.Cut(strings.TrimRight(line, "\r\n"), "\t")
	w := bufio.NewWriter(conn)
	for _, out := range h(verb, arg) {
		w.WriteString(out)
		w.WriteByte('\n')
	}
	w.Flush()
}

// Listen starts the server socket. It fails if a watcher is already running.
func Listen() (net.Listener, error) {
	if Running() {
		return nil, errors.New("a watcher is already running")
	}
	return listen()
}
