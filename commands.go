// Package hpt embeds _.json, the list of built-in "hpt COMMAND TARGET" commands.
// To add a command, edit _.json (see "Contributing" in the README); no code changes are needed.
package hpt

import _ "embed"

// CommandsJSON is the content of _.json.
//
//go:embed _.json
var CommandsJSON []byte
