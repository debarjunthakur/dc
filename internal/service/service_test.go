package service

import (
	"strings"
	"testing"
)

func TestGeneratedDefinitions(t *testing.T) {
	cases := map[string][]string{
		systemdUnit("/home/u/.local/bin/dc-helper"):   {`ExecStart="/home/u/.local/bin/dc-helper" watch`, "WantedBy=default.target", "Restart=on-failure"},
		launchdPlist("/u/dc-helper", "/u/log"):        {"<key>RunAtLoad</key><true/>", "<key>KeepAlive</key><true/>", Label, "<string>watch</string>"},
		taskXML(`C:\dc & co\dc-watcher.exe`, `PC\me`): {"<LogonTrigger>", `<UserId>PC\me</UserId>`, "LeastPrivilege", `C:\dc &amp; co\dc-watcher.exe`, "<Hidden>true</Hidden>"},
	}
	for got, wants := range cases {
		for _, want := range wants {
			if !strings.Contains(got, want) {
				t.Errorf("missing %q in:\n%s", want, got)
			}
		}
	}
}
