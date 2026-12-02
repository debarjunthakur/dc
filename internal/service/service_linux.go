//go:build linux

package service

import (
	"os"
	"path/filepath"

	"github.com/debarjunthakur/hpt/internal/config"
)

// Describe says what Install will create, for the installer's confirmation list.
func Describe() string { return "systemd user service " + Name + ".service (" + unitPath() + ")" }

func unitPath() string {
	base := os.Getenv("XDG_CONFIG_HOME")
	if base == "" {
		base = filepath.Join(config.Home(), ".config")
	}
	return filepath.Join(base, "systemd", "user", Name+".service")
}

// Install writes the unit and runs systemctl --user enable --now.
func Install(exe string) error {
	if err := os.MkdirAll(filepath.Dir(unitPath()), 0o755); err != nil {
		return err
	}
	if err := os.WriteFile(unitPath(), []byte(systemdUnit(exe)), 0o644); err != nil {
		return err
	}
	if err := run("systemctl", "--user", "daemon-reload"); err != nil {
		return err
	}
	if err := run("systemctl", "--user", "enable", "--now", Name+".service"); err != nil {
		return err
	}
	return run("systemctl", "--user", "restart", Name+".service") // pick up a replaced binary
}

// Remove stops and disables the service and deletes the unit.
func Remove() error {
	if _, err := os.Stat(unitPath()); err != nil {
		return nil
	}
	run("systemctl", "--user", "disable", "--now", Name+".service") // best effort: no systemd session in containers
	if err := os.Remove(unitPath()); err != nil {
		return err
	}
	run("systemctl", "--user", "daemon-reload")
	return nil
}

// Restart restarts the running service.
func Restart() error { return run("systemctl", "--user", "restart", Name+".service") }

// Installed reports whether the unit exists.
func Installed() bool { _, err := os.Stat(unitPath()); return err == nil }
