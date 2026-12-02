package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"os/signal"
	"syscall"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/watch"
)

const maxLogBytes = 1 << 20

// cmdWatch runs the watcher in the foreground. The service runs this command.
// Output goes to the log file because the Windows build has no console.
func cmdWatch() error {
	if err := os.MkdirAll(config.DataDir(), 0o755); err != nil {
		return err
	}
	logger, closeLog, err := openLog()
	if err != nil {
		return err
	}
	defer closeLog()
	d := &watch.Daemon{
		Roots: config.Roots(), Excludes: config.Excludes(), CachePath: config.CachePath(),
		Logf: logger.Printf,
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	logger.Printf("hpt-helper %s starting", version)
	if err := d.Run(ctx); err != nil {
		logger.Printf("stopped: %v", err)
		return fmt.Errorf("watch: %w", err)
	}
	logger.Printf("stopped")
	return nil
}

// openLog opens the log file, starting a fresh one when it grows past 1 MiB.
func openLog() (*log.Logger, func(), error) {
	path := config.LogPath()
	flags := os.O_CREATE | os.O_WRONLY | os.O_APPEND
	if fi, err := os.Stat(path); err == nil && fi.Size() > maxLogBytes {
		flags = os.O_CREATE | os.O_WRONLY | os.O_TRUNC
	}
	f, err := os.OpenFile(path, flags, 0o600)
	if err != nil {
		return nil, nil, err
	}
	return log.New(f, "", log.LstdFlags), func() { f.Close() }, nil
}
