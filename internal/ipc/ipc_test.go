package ipc

import (
	"errors"
	"os"
	"sync"
	"testing"
)

func withTempDataDir(t *testing.T) string {
	t.Helper()
	dir, err := os.MkdirTemp("", "hpt-ipc-*")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	t.Setenv("HPT_DATA_DIR", dir)
	return dir
}

func startTestServer(t *testing.T, h Handler) func() {
	t.Helper()
	l, err := Listen()
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	done := make(chan struct{})
	go func() {
		defer close(done)
		Serve(l, h)
	}()
	stop := func() {
		l.Close()
		<-done
	}
	t.Cleanup(stop)
	return stop
}

func TestRequestNoWatcher(t *testing.T) {
	withTempDataDir(t)

	if Running() {
		t.Fatal("Running() = true, want false when no watcher is listening")
	}

	got, err := Request("ping", "")
	if !errors.Is(err, ErrNoWatcher) {
		t.Fatalf("Request() err = %v, want ErrNoWatcher", err)
	}
	if got != nil {
		t.Fatalf("Request() lines = %v, want nil", got)
	}
}

func TestListenServeAndRequest(t *testing.T) {
	withTempDataDir(t)

	startTestServer(t, func(verb, arg string) []string {
		switch verb {
		case "ping":
			return []string{"ok"}
		case "echo":
			return []string{verb, arg}
		case "empty":
			return nil
		default:
			return []string{"unknown:" + verb}
		}
	})

	if !Running() {
		t.Fatal("Running() = false, want true while server is active")
	}

	lines, err := Request("echo", "hello\tworld")
	if err != nil {
		t.Fatalf("Request(echo): %v", err)
	}
	if len(lines) != 2 || lines[0] != "echo" || lines[1] != "hello\tworld" {
		t.Fatalf("Request(echo) = %v, want [echo hello\\tworld]", lines)
	}

	lines, err = Request("empty", "")
	if err != nil {
		t.Fatalf("Request(empty): %v", err)
	}
	if len(lines) != 0 {
		t.Fatalf("Request(empty) = %v, want empty", lines)
	}
}

func TestListenRejectsSecondWatcher(t *testing.T) {
	withTempDataDir(t)

	startTestServer(t, func(verb, arg string) []string {
		return []string{"ok"}
	})

	l2, err := Listen()
	if err == nil {
		l2.Close()
		t.Fatal("second Listen() succeeded, want error")
	}
}

func TestServeConcurrentRequestsAndShutdown(t *testing.T) {
	withTempDataDir(t)

	stop := startTestServer(t, func(verb, arg string) []string {
		return []string{verb + ":" + arg}
	})

	const workers = 10
	var wg sync.WaitGroup
	errs := make(chan error, workers)
	for i := range workers {
		wg.Add(1)
		go func(id int) {
			defer wg.Done()
			arg := string(rune('a' + id))
			lines, err := Request("q", arg)
			if err != nil {
				errs <- err
				return
			}
			if len(lines) != 1 || lines[0] != "q:"+arg {
				errs <- errors.New("unexpected reply")
			}
		}(i)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Errorf("concurrent Request failed: %v", err)
	}

	stop()
	if Running() {
		t.Fatal("Running() = true after listener closed, want false")
	}
}
