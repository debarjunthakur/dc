package config

import (
	"bytes"
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"

	"github.com/debarjunthakur/hpt"
)

// Command is one "hpt NAME TARGET" command.
type Command struct {
	Name  string `json:"name"`  // the word typed after hpt
	Run   string `json:"run"`   // program and arguments, split on spaces, run inside the folder
	About string `json:"about"` // one line saying what it does
	// Resume is the whole command that continues the last session in the folder.
	// Only commands that have it count as agents.
	Resume string `json:"resume,omitempty"`
	// GUI programs open their own window and return, so several folders need no tabs.
	GUI bool `json:"gui,omitempty"`
}

// builtinCommands parses _.json. Unknown fields are errors so a typo cannot pass the tests.
func builtinCommands() ([]Command, error) {
	dec := json.NewDecoder(bytes.NewReader(hpt.CommandsJSON))
	dec.DisallowUnknownFields()
	var list []Command
	if err := dec.Decode(&list); err != nil {
		return nil, fmt.Errorf("_.json: %w", err)
	}
	return list, nil
}

// Commands returns the built-in commands with the user's commands file applied on top.
// A file line "name" runs "name .", and "name=args" runs "name args".
func Commands() ([]Command, error) {
	list, err := builtinCommands()
	if err != nil {
		return nil, err
	}
	at := map[string]int{}
	for i, c := range list {
		at[c.Name] = i
	}
	for _, line := range ReadLines(filepath.Join(SettingsDir(), "commands")) {
		name, args, hasArgs := strings.Cut(line, "=")
		if !hasArgs {
			args = "."
		}
		if name = strings.TrimSpace(name); name == "" {
			continue
		}
		c := Command{Name: name, Run: strings.Join(strings.Fields(name+" "+args), " "), About: "from your commands file"}
		if i, ok := at[name]; ok {
			c.Resume, c.GUI = list[i].Resume, list[i].GUI // your line says how to run it, not what it is
			list[i] = c
		} else {
			at[name] = len(list)
			list = append(list, c)
		}
	}
	return list, nil
}
