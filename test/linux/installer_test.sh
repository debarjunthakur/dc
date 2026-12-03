#!/usr/bin/env bash
# Tests install/install.sh in a clean HOME against a fake release. Needs python3 (pty) and Go.
# Run inside the test container (test/linux/Dockerfile) or any Linux box.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PTY="python3 $ROOT/test/shell/pty_run.py"
REL=$(mktemp -d)
mkdir -p "$REL/release"
(cd "$ROOT" && GOOS=linux GOARCH=$(go env GOARCH) go build -o "$REL/release/hpt-helper_linux_$(go env GOARCH)" ./cmd/hpt-helper) || exit 2
(cd "$REL/release" && sha256sum hpt-helper_linux_* > checksums.txt)
export HPT_BASE_URL=file://$REL/release

pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "  ok   $1"; }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; [ -n "${2:-}" ] && echo "       $2"; }
newhome() { H=$(mktemp -d); export HOME=$H; unset XDG_CONFIG_HOME; touch "$H/.bashrc"; }
blocks() { grep -c '>>> hpt' "$HOME/.bashrc"; }
# age FILE: stands in for an older release. Some kernels free a just-run program a moment late ("Text file busy"), so retry.
age() { for _ in 1 2 3 4 5 6 7 8 9 10; do (echo old >> "$1") 2>/dev/null && return 0; sleep 0.2; done; echo old >> "$1"; }
install_pty() { $PTY sh "cat $ROOT/install/install.sh | sh -s -- $1" "${@:2}"; }   # piped, like curl | sh

echo "== installer: auto, piped through sh (answers come from the terminal) =="
newhome
out=$(install_pty "" a y)
case $out in *"Install hpt automatically, or step by step?"*) ok "asks auto or manual first" ;; *) bad "mode question missing" "$out" ;; esac
case $out in *"Background watcher:"*"Undo everything later"*"Go ahead?"*) ok "lists the plan before asking" ;; *) bad "plan not shown" "$out" ;; esac
[ -x "$HOME/.local/bin/hpt-helper" ] && ok "binary installed" || bad "binary missing" "$out"
case $out in *"checksum ok"*) ok "checksum verified" ;; *) bad "checksum not verified" ;; esac
[ "$(blocks)" = 1 ] && ok "profile block added once" || bad "profile block count $(blocks)"
[ -f "$HOME/.config/hpt/hpt.sh" ] && ok "shell function written" || bad "hpt.sh missing"
[ -s "$HOME/.config/hpt/index.hpt" ] && ok "first scan done" || bad "no index"
bash -c ". $HOME/.bashrc; type hpt >/dev/null && command -v hpt-helper >/dev/null" && ok "new shell has hpt and hpt-helper" || bad "new shell cannot see hpt"
case $out in *"could not create the service"*|*"installed:"*) ok "service step ran (or fell back without root)" ;; *) bad "service step output missing" "$out" ;; esac

echo "== installer: re-run is idempotent =="
install_pty "" a y >/dev/null
[ "$(blocks)" = 1 ] && ok "still exactly one profile block" || bad "duplicated profile block ($(blocks))"

echo "== installer: uninstall =="
out=$($PTY sh "cat $ROOT/install/install.sh | sh -s -- --uninstall" y)
case $out in *"Remove all of this?"*) ok "confirms before deleting" ;; *) bad "no confirmation" "$out" ;; esac
[ ! -e "$HOME/.local/bin/hpt-helper" ] && ok "binary removed" || bad "binary left behind"
[ "$(blocks)" = 0 ] && ok "profile lines removed" || bad "profile lines left"
[ ! -e "$HOME/.config/hpt/hpt.sh" ] && [ ! -e "$HOME/.config/hpt/index.hpt" ] && ok "shell file and cache removed" || bad "files left in ~/.config/hpt: $(ls "$HOME/.config/hpt")"
[ ! -e "$HOME/.config/systemd/user/hpt-watcher.service" ] && ok "no service unit left" || bad "service unit left"

echo "== installer: Enter means yes =="
newhome
out=$(install_pty "" a '')
case $out in *"Go ahead? [Y/n]"*) ok "the question shows yes as the default" ;; *) bad "prompt" "$out" ;; esac
[ -x "$HOME/.local/bin/hpt-helper" ] && ok "Enter installs" || bad "Enter did not install" "$out"
out=$($PTY sh "cat $ROOT/install/install.sh | sh -s -- --uninstall" '')
case $out in *"Remove all of this? [y/N]"*) ok "uninstall still defaults to no" ;; *) bad "uninstall prompt" "$out" ;; esac
[ -x "$HOME/.local/bin/hpt-helper" ] && ok "Enter does not uninstall" || bad "Enter uninstalled"

echo "== installer: every shell found =="
newhome
# a stand-in pwsh, so the PowerShell profile is set up too (fish and zsh are really installed)
STUBS=$(mktemp -d); printf '#!/bin/sh\nexit 0\n' > "$STUBS/pwsh"; chmod +x "$STUBS/pwsh"
OLDPATH=$PATH; export PATH="$STUBS:$PATH"
FISHCONF=$HOME/.config/fish/conf.d/hpt.fish
PSPROFILE=$HOME/.config/powershell/profile.ps1
out=$(install_pty "" a y)
case $out in *"Shells found: bash zsh fish PowerShell"*) ok "says which shells it found" ;; *) bad "shells not listed" "$out" ;; esac
case $out in *".bashrc"*".zshrc"*"conf.d/hpt.fish"*"powershell/profile.ps1"*) ok "lists what changes in each shell" ;; *) bad "changes not listed" "$out" ;; esac
[ -f "$FISHCONF" ] && [ -f "$HOME/.config/hpt/hpt.fish" ] && ok "fish set up" || bad "fish missing" "$out"
fish -c 'type -q hpt; and type -q hpt-helper' && ok "a new fish has hpt and hpt-helper" || bad "fish cannot see hpt"
zsh -ic 'whence hpt >/dev/null' 2>/dev/null && ok "a new zsh has hpt" || bad "zsh cannot see hpt"
grep -q '>>> hpt >>>' "$PSPROFILE" && grep -q 'hpt.ps1' "$PSPROFILE" && [ -f "$HOME/.config/hpt/hpt.ps1" ] && ok "PowerShell profile set up" || bad "pwsh profile" "$(cat "$PSPROFILE" 2>&1)"
install_pty "" a y >/dev/null
[ "$(grep -c '>>> hpt' "$PSPROFILE")" = 1 ] && ok "re-run keeps one PowerShell block" || bad "duplicated pwsh block"
for f in hpt.sh hpt.fish hpt.ps1; do echo stale > "$HOME/.config/hpt/$f"; done
age "$HOME/.local/bin/hpt-helper"
sh "$ROOT/install/install.sh" --update </dev/null >/dev/null 2>&1
grep -q '^hpt()' "$HOME/.config/hpt/hpt.sh" && grep -q '^function hpt ' "$HOME/.config/hpt/hpt.fish" && grep -q '^function hpt {' "$HOME/.config/hpt/hpt.ps1" && ok "update rewrites every shell's function" || bad "update left a function stale"
$PTY sh "cat $ROOT/install/install.sh | sh -s -- --uninstall" y >/dev/null
[ ! -e "$FISHCONF" ] && [ ! -e "$HOME/.config/hpt/hpt.fish" ] && [ ! -e "$HOME/.config/hpt/hpt.ps1" ] && ! grep -q '>>> hpt' "$PSPROFILE" && ok "uninstall cleans every shell" || bad "left behind" "$(ls -R "$HOME/.config")"
export PATH=$OLDPATH

echo "== installer: declining changes nothing =="
newhome
install_pty "" a n >/dev/null
[ ! -e "$HOME/.local/bin/hpt-helper" ] && [ "$(blocks)" = 0 ] && ok "answering n installs nothing" || bad "something was installed"
$PTY sh "cat $ROOT/install/install.sh | sh -s -- --uninstall" n >/dev/null
ok "declining uninstall is accepted"

echo "== installer: manual mode =="
newhome
out=$(install_pty "--manual" y y y y y y y y y y y y y y y y)
case $out in *'$ mkdir -p'*"Run this step?"*) ok "shows each command and asks" ;; *) bad "manual steps not shown" "$out" ;; esac
case $out in *"hpt-helper scan"*) ok "tells the user to run hpt-helper scan" ;; *) bad "no scan reminder" ;; esac
[ ! -e "$HOME/.config/systemd/user/hpt-watcher.service" ] && ! $HOME/.local/bin/hpt-helper service status | grep -q 'installed: true' && ok "no service created" || bad "manual mode created a service"
[ "$(blocks)" = 1 ] && ok "profile integrated" || bad "profile block count $(blocks)"
newhome
out=$(install_pty "--manual" n n n n n n n n n n n n n n n n)
[ ! -e "$HOME/.local/bin/hpt-helper" ] && ok "skipping every step installs nothing" || bad "installed despite skips"

echo "== installer: update =="
newhome
sh "$ROOT/install/install.sh" --auto --yes --no-service </dev/null >/dev/null 2>&1
helper=$HOME/.local/bin/hpt-helper
out=$(sh "$ROOT/install/install.sh" --update </dev/null 2>&1)
case $out in *"already up to date"*) ok "--update with the latest release changes nothing" ;; *) bad "up to date not detected" "$out" ;; esac
age "$helper" # an older release: still runs, different checksum
echo stale > "$HOME/.config/hpt/hpt.sh"
out=$(sh "$ROOT/install/install.sh" --update </dev/null 2>&1)
case $out in *"Updated to"*) ok "--update replaces an older version without questions" ;; *) bad "update failed" "$out" ;; esac
cmp -s "$helper" "$REL"/release/hpt-helper_linux_* && ok "binary is the released one" || bad "binary not replaced"
grep -q '^hpt()' "$HOME/.config/hpt/hpt.sh" && ok "shell function rewritten" || bad "hpt.sh stale"
[ "$(blocks)" = 1 ] && ok "profile left alone" || bad "profile block count $(blocks)"
[ ! -e "$HOME/.config/systemd/user/hpt-watcher.service" ] && ok "update adds no service" || bad "update created a service"
age "$helper"; cp "$helper" "$REL/before"
cp "$REL/release/checksums.txt" "$REL/good.txt"; sed -i 's/^[0-9a-f]\{8\}/00000000/' "$REL/release/checksums.txt"
out=$(sh "$ROOT/install/install.sh" --update </dev/null 2>&1)
case $out in *"checksum mismatch"*) ok "update aborts on checksum mismatch" ;; *) bad "mismatch not detected" "$out" ;; esac
cmp -s "$helper" "$REL/before" && ok "old binary kept after mismatch" || bad "binary changed despite mismatch"
cp "$REL/good.txt" "$REL/release/checksums.txt"
newhome
out=$(sh "$ROOT/install/install.sh" --update </dev/null 2>&1)
case $out in *"run the installer without --update"*) ok "--update needs an installed hpt" ;; *) bad "update without install" "$out" ;; esac
[ ! -e "$HOME/.local/bin/hpt-helper" ] && ok "nothing installed by --update" || bad "--update installed"

echo "== installer: safety =="
newhome
cp "$REL/release/checksums.txt" "$REL/good.txt"
sed -i -E 's/^[0-9a-f]{8}/00000000/' "$REL/release/checksums.txt"
out=$(install_pty "" a y)
case $out in *"checksum mismatch"*) ok "aborts on checksum mismatch" ;; *) bad "mismatch not detected" "$out" ;; esac
[ ! -e "$HOME/.local/bin/hpt-helper" ] && ok "nothing installed after mismatch" || bad "installed despite mismatch"
cp "$REL/good.txt" "$REL/release/checksums.txt"
out=$(sh "$ROOT/install/install.sh" </dev/null 2>&1 | tr -d '\r')
case $out in *"no terminal"*) ok "refuses to change anything without a terminal or --yes" ;; *) bad "ran without a terminal" "$out" ;; esac
[ ! -e "$HOME/.local/bin/hpt-helper" ] && ok "non-interactive run changed nothing" || bad "non-interactive run installed"
out=$(sh "$ROOT/install/install.sh" --auto --yes </dev/null 2>&1)
[ -x "$HOME/.local/bin/hpt-helper" ] && ok "--auto --yes works in scripts" || bad "--yes install failed" "$out"
sh "$ROOT/install/install.sh" --uninstall --yes </dev/null >/dev/null 2>&1
[ ! -e "$HOME/.local/bin/hpt-helper" ] && ok "--uninstall --yes works in scripts" || bad "uninstall --yes failed"

echo "== installer: old dc install =="
# a fake old dc: a stub helper that records how it was called, a profile block, a unit and settings
olddc() {
  newhome
  mkdir -p "$HOME/.local/bin" "$HOME/.config/dc" "$HOME/.config/systemd/user" "$HOME/.config/hpt"
  printf '#!/bin/sh
echo "$*" >> "$HOME/old-calls"
' > "$HOME/.local/bin/dc-helper"; chmod +x "$HOME/.local/bin/dc-helper"
  printf 'keep me
# >>> dc (directory commander) >>>
. /old/dc.sh
# <<< dc <<<
and me
' > "$HOME/.bashrc"
  echo unit > "$HOME/.config/systemd/user/dc-watcher.service"
  echo old-exclude > "$HOME/.config/dc/exclude"
  echo "nano=-l" > "$HOME/.config/dc/commands"
  echo mine > "$HOME/.config/hpt/commands"
}
olddc
out=$(install_pty "" a y n)
case $out in *"Found an old dc install"*"dc-helper"*"Remove it"*) ok "lists the old install and asks" ;; *) bad "old install not listed" "$out" ;; esac
[ -x "$HOME/.local/bin/dc-helper" ] && grep -q "dc (directory" "$HOME/.bashrc" && [ ! -e "$HOME/old-calls" ] && ok "answering n leaves old dc alone" || bad "old dc touched despite n"
olddc
out=$(install_pty "" a y y)
[ ! -e "$HOME/.local/bin/dc-helper" ] && ok "old binary removed" || bad "old binary left" "$out"
[ "$(cat "$HOME/old-calls" 2>/dev/null)" = "--uninstall --yes" ] && ok "old helper removes its own service" || bad "old uninstall not run" "$out"
[ ! -e "$HOME/.config/systemd/user/dc-watcher.service" ] && ok "old unit gone" || bad "old unit left"
! grep -q "dc (directory" "$HOME/.bashrc" && grep -q "keep me" "$HOME/.bashrc" && grep -q "and me" "$HOME/.bashrc" && [ "$(blocks)" = 1 ] && ok "old block replaced, other lines kept" || bad "bashrc wrong" "$(cat "$HOME/.bashrc")"
[ "$(cat "$HOME/.config/hpt/exclude")" = old-exclude ] && ok "settings copied" || bad "exclude not copied"
[ "$(cat "$HOME/.config/hpt/commands")" = mine ] && ok "existing settings not overwritten" || bad "commands overwritten"
[ -f "$HOME/.config/dc/exclude" ] && ok "old settings kept" || bad "old settings deleted"
newhome
out=$(install_pty "" a y)
case $out in *"old dc"*) bad "mentions old dc when there is none" "$out" ;; *) ok "no old dc, no question" ;; esac
olddc
out=$(sh "$ROOT/install/install.sh" --update </dev/null 2>&1)
case $out in *"renamed to hpt"*) ok "--update on an old dc install says to run the installer" ;; *) bad "no rename hint" "$out" ;; esac

echo
echo "installer: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
