//go:build darwin

package service

import (
	"fmt"
	"os"
	"path/filepath"

	"github.com/debarjunthakur/hpt/internal/config"
)

// Describe says what Install will create, for the installer's confirmation list.
func Describe() string { return "launchd LaunchAgent " + Label + " (" + plistPath() + ")" }

func plistPath() string {
	return filepath.Join(config.Home(), "Library", "LaunchAgents", Label+".plist")
}

func domain() string { return fmt.Sprintf("gui/%d", os.Getuid()) }

// Install writes the LaunchAgent (RunAtLoad, KeepAlive) and loads it.
func Install(exe string) error {
	if err := os.MkdirAll(filepath.Dir(plistPath()), 0o755); err != nil {
		return err
	}
	if err := os.WriteFile(plistPath(), []byte(launchdPlist(exe, config.LogPath())), 0o644); err != nil {
		return err
	}
	run("launchctl", "bootout", domain()+"/"+Label) // replace a previous copy; ignore "not loaded"
	if err := run("launchctl", "bootstrap", domain(), plistPath()); err != nil {
		return run("launchctl", "load", "-w", plistPath())
	}
	return nil
}

// Remove unloads the LaunchAgent and deletes the plist.
func Remove() error {
	if _, err := os.Stat(plistPath()); err != nil {
		return nil
	}
	if err := run("launchctl", "bootout", domain()+"/"+Label); err != nil {
		run("launchctl", "unload", "-w", plistPath())
	}
	return os.Remove(plistPath())
}

// Restart restarts the LaunchAgent.
func Restart() error { return run("launchctl", "kickstart", "-k", domain()+"/"+Label) }

// Installed reports whether the plist exists.
func Installed() bool { _, err := os.Stat(plistPath()); return err == nil }
