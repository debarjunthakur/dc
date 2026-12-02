// Package shell embeds the shell integration scripts so hpt-helper can print them.
package shell

import (
	_ "embed"
	"fmt"
)

//go:embed hpt.sh
var posix string

//go:embed hpt.ps1
var powershell string

// Script returns the integration script for bash, zsh or powershell.
func Script(name string) (string, error) {
	switch name {
	case "bash", "zsh", "sh":
		return posix, nil
	case "powershell", "pwsh":
		return powershell, nil
	}
	return "", fmt.Errorf("unknown shell %q (use bash, zsh or powershell)", name)
}
