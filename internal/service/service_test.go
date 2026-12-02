package service

import (
	"encoding/xml"
	"io"
	"strings"
	"testing"
)

func TestGeneratedDefinitions(t *testing.T) {
	cases := map[string][]string{
		systemdUnit("/home/u/.local/bin/hpt-helper"):    {`ExecStart="/home/u/.local/bin/hpt-helper" watch`, "WantedBy=default.target", "Restart=on-failure"},
		launchdPlist("/u/hpt-helper", "/u/log"):         {"<key>RunAtLoad</key><true/>", "<key>KeepAlive</key><true/>", Label, "<string>watch</string>"},
		taskXML(`C:\hpt & co\hpt-watcher.exe`, `PC\me`): {"<LogonTrigger>", `<UserId>PC\me</UserId>`, "LeastPrivilege", `C:\hpt &amp; co\hpt-watcher.exe`, "<Hidden>true</Hidden>"},
	}
	for got, wants := range cases {
		for _, want := range wants {
			if !strings.Contains(got, want) {
				t.Errorf("missing %q in:\n%s", want, got)
			}
		}
	}
}

func TestGeneratedXMLIsWellFormed(t *testing.T) {
	for name, doc := range map[string]string{"launchd plist": launchdPlist("/u/a & b/hpt-helper", "/u/log"), "task xml": taskXML(`C:/a & b/hpt-watcher.exe`, `PC/me`)} {
		dec := xml.NewDecoder(strings.NewReader(doc))
		dec.Strict = false
		dec.CharsetReader = func(_ string, in io.Reader) (io.Reader, error) { return in, nil } // the UTF-16 header is applied when the file is written
		for {
			if _, err := dec.Token(); err == io.EOF {
				break
			} else if err != nil {
				t.Fatalf("%s: %v", name, err)
			}
		}
	}
}
