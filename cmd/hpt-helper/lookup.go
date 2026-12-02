package main

import (
	"fmt"
	"os"
	"time"

	"github.com/debarjunthakur/hpt/internal/config"
	"github.com/debarjunthakur/hpt/internal/index"
	"github.com/debarjunthakur/hpt/internal/ipc"
	"github.com/debarjunthakur/hpt/internal/watch"
)

// cmdLookup answers query and complete: from the watcher if it runs, else from the cache file.
func cmdLookup(verb string, args []string) error {
	f, err := parseLookup(verb, args)
	if err != nil {
		return err
	}
	lines, err := ipc.Request(verb, watch.QueryArg(f.limit, f.all, f.text))
	if err != nil {
		lines = lookupCache(verb, f)
	}
	for _, l := range lines {
		fmt.Println(l)
	}
	if verb == "query" && len(lines) == 0 {
		os.Exit(1)
	}
	return nil
}

func lookupCache(verb string, f lookupFlags) []string {
	ix := index.Open(config.CachePath(), config.Roots(), config.Excludes())
	if verb == "complete" {
		return watch.FormatComplete(ix.Complete(f.text, f.limit))
	}
	return ix.Query(f.text, f.limit, f.all)
}

// cmdScan rebuilds the index, through the watcher when one is running so its memory stays in sync.
func cmdScan() error {
	if lines, err := ipc.Request("rescan", ""); err == nil && len(lines) > 0 {
		fmt.Println("watcher is running: rescan started (restart the service after changing roots)")
		return nil
	}
	start := time.Now()
	ix := index.Scan(config.Roots(), config.Excludes())
	if err := ix.Save(config.CachePath()); err != nil {
		return err
	}
	fmt.Printf("indexed %d folders in %s\n", len(ix.Entries), time.Since(start).Round(time.Millisecond))
	return nil
}

func cmdStatus() error {
	fmt.Println("roots:  ", config.Roots())
	fmt.Println("cache:  ", config.CachePath())
	lines, err := ipc.Request("status", "")
	if err != nil {
		fmt.Println("watcher: not running (new folders appear after `hpt-helper scan`)")
		return nil
	}
	fmt.Println("watcher: running")
	for _, l := range lines {
		fmt.Println("  " + l)
	}
	return nil
}

// cmdCommands prints "name<TAB>run<TAB>about" for the shell functions.
func cmdCommands() error {
	list, err := config.Commands()
	if err != nil {
		return err
	}
	for _, c := range list {
		fmt.Printf("%s\t%s\t%s\n", c.Name, c.Run, c.About)
	}
	return nil
}
