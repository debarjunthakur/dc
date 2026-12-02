#!/usr/bin/env bash
# Runs inside the test container: unit, integration and shell tests on Linux.
set -e
go vet ./...
go test -count=1 ./...
bash test/shell/test_hpt.sh bash
zsh test/shell/test_hpt.sh zsh
fish test/shell/test_hpt.fish
bash test/linux/installer_test.sh
