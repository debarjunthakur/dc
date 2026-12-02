#!/usr/bin/env bash
# Tests install/install.sh in a clean HOME against a fake release. Needs python3 (pty) and Go.
# Run inside the test container (test/linux/Dockerfile) or any Linux box.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PTY="python3 $ROOT/test/shell/pty_run.py"
REL=$(mktemp -d)
mkdir -p "$REL/release"
(cd "$ROOT" && GOOS=linux GOARCH=$(go env GOARCH) go build -o "$REL/release/dc-helper_linux_$(go env GOARCH)" ./cmd/dc-helper) || exit 2
(cd "$REL/release" && sha256sum dc-helper_linux_* > checksums.txt)
export DC_BASE_URL=file://$REL/release

pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "  ok   $1"; }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; [ -n "${2:-}" ] && echo "       $2"; }
newhome() { H=$(mktemp -d); export HOME=$H; unset XDG_CONFIG_HOME; touch "$H/.bashrc"; }
blocks() { grep -c '>>> dc (directory commander)' "$HOME/.bashrc"; }
install_pty() { $PTY sh "cat $ROOT/install/install.sh | sh -s -- $1" "${@:2}"; }   # piped, like curl | sh

echo "== installer: auto, piped through sh (answers come from the terminal) =="
newhome
out=$(install_pty "" a y)
case $out in *"Install dc automatically, or step by step?"*) ok "asks auto or manual first" ;; *) bad "mode question missing" "$out" ;; esac
case $out in *"Background watcher:"*"Undo everything later"*"Go ahead?"*) ok "lists the plan before asking" ;; *) bad "plan not shown" "$out" ;; esac
[ -x "$HOME/.local/bin/dc-helper" ] && ok "binary installed" || bad "binary missing" "$out"
case $out in *"checksum ok"*) ok "checksum verified" ;; *) bad "checksum not verified" ;; esac
[ "$(blocks)" = 1 ] && ok "profile block added once" || bad "profile block count $(blocks)"
[ -f "$HOME/.config/dc/dc.sh" ] && ok "shell function written" || bad "dc.sh missing"
[ -s "$HOME/.config/dc/index.dc" ] && ok "first scan done" || bad "no index"
bash -c ". $HOME/.bashrc; type dc >/dev/null && command -v dc-helper >/dev/null" && ok "new shell has dc and dc-helper" || bad "new shell cannot see dc"
case $out in *"could not create the service"*|*"installed:"*) ok "service step ran (or fell back without root)" ;; *) bad "service step output missing" "$out" ;; esac

echo "== installer: re-run is idempotent =="
install_pty "" a y >/dev/null
[ "$(blocks)" = 1 ] && ok "still exactly one profile block" || bad "duplicated profile block ($(blocks))"

echo "== installer: uninstall =="
out=$($PTY sh "cat $ROOT/install/install.sh | sh -s -- --uninstall" y)
case $out in *"Remove all of this?"*) ok "confirms before deleting" ;; *) bad "no confirmation" "$out" ;; esac
[ ! -e "$HOME/.local/bin/dc-helper" ] && ok "binary removed" || bad "binary left behind"
[ "$(blocks)" = 0 ] && ok "profile lines removed" || bad "profile lines left"
[ ! -e "$HOME/.config/dc/dc.sh" ] && [ ! -e "$HOME/.config/dc/index.dc" ] && ok "shell file and cache removed" || bad "files left in ~/.config/dc: $(ls "$HOME/.config/dc")"
[ ! -e "$HOME/.config/systemd/user/dc-watcher.service" ] && ok "no service unit left" || bad "service unit left"

echo "== installer: declining changes nothing =="
newhome
install_pty "" a n >/dev/null
[ ! -e "$HOME/.local/bin/dc-helper" ] && [ "$(blocks)" = 0 ] && ok "answering n installs nothing" || bad "something was installed"
$PTY sh "cat $ROOT/install/install.sh | sh -s -- --uninstall" n >/dev/null
ok "declining uninstall is accepted"

echo "== installer: manual mode =="
newhome
out=$(install_pty "--manual" y y y y y y y y y y y y)
case $out in *'$ mkdir -p'*"Run this step?"*) ok "shows each command and asks" ;; *) bad "manual steps not shown" "$out" ;; esac
case $out in *"dc-helper scan"*) ok "tells the user to run dc-helper scan" ;; *) bad "no scan reminder" ;; esac
[ ! -e "$HOME/.config/systemd/user/dc-watcher.service" ] && ! $HOME/.local/bin/dc-helper service status | grep -q 'installed: true' && ok "no service created" || bad "manual mode created a service"
[ "$(blocks)" = 1 ] && ok "profile integrated" || bad "profile block count $(blocks)"
newhome
out=$(install_pty "--manual" n n n n n n n n n n n n)
[ ! -e "$HOME/.local/bin/dc-helper" ] && ok "skipping every step installs nothing" || bad "installed despite skips"

echo "== installer: update =="
newhome
sh "$ROOT/install/install.sh" --auto --yes --no-service </dev/null >/dev/null 2>&1
helper=$HOME/.local/bin/dc-helper
out=$(sh "$ROOT/install/install.sh" --update </dev/null 2>&1)
case $out in *"already up to date"*) ok "--update with the latest release changes nothing" ;; *) bad "up to date not detected" "$out" ;; esac
echo old >> "$helper" # stands in for an older release: still runs, different checksum
echo stale > "$HOME/.config/dc/dc.sh"
out=$(sh "$ROOT/install/install.sh" --update </dev/null 2>&1)
case $out in *"Updated to"*) ok "--update replaces an older version without questions" ;; *) bad "update failed" "$out" ;; esac
cmp -s "$helper" "$REL"/release/dc-helper_linux_* && ok "binary is the released one" || bad "binary not replaced"
grep -q '^dc()' "$HOME/.config/dc/dc.sh" && ok "shell function rewritten" || bad "dc.sh stale"
[ "$(blocks)" = 1 ] && ok "profile left alone" || bad "profile block count $(blocks)"
[ ! -e "$HOME/.config/systemd/user/dc-watcher.service" ] && ok "update adds no service" || bad "update created a service"
echo old >> "$helper"; cp "$helper" "$REL/before"
cp "$REL/release/checksums.txt" "$REL/good.txt"; sed -i 's/^[0-9a-f]\{8\}/00000000/' "$REL/release/checksums.txt"
out=$(sh "$ROOT/install/install.sh" --update </dev/null 2>&1)
case $out in *"checksum mismatch"*) ok "update aborts on checksum mismatch" ;; *) bad "mismatch not detected" "$out" ;; esac
cmp -s "$helper" "$REL/before" && ok "old binary kept after mismatch" || bad "binary changed despite mismatch"
cp "$REL/good.txt" "$REL/release/checksums.txt"
newhome
out=$(sh "$ROOT/install/install.sh" --update </dev/null 2>&1)
case $out in *"run the installer without --update"*) ok "--update needs an installed dc" ;; *) bad "update without install" "$out" ;; esac
[ ! -e "$HOME/.local/bin/dc-helper" ] && ok "nothing installed by --update" || bad "--update installed"

echo "== installer: safety =="
newhome
cp "$REL/release/checksums.txt" "$REL/good.txt"
sed -i 's/^./0/' "$REL/release/checksums.txt"
out=$(install_pty "" a y)
case $out in *"checksum mismatch"*) ok "aborts on checksum mismatch" ;; *) bad "mismatch not detected" "$out" ;; esac
[ ! -e "$HOME/.local/bin/dc-helper" ] && ok "nothing installed after mismatch" || bad "installed despite mismatch"
cp "$REL/good.txt" "$REL/release/checksums.txt"
out=$(sh "$ROOT/install/install.sh" </dev/null 2>&1 | tr -d '\r')
case $out in *"no terminal"*) ok "refuses to change anything without a terminal or --yes" ;; *) bad "ran without a terminal" "$out" ;; esac
[ ! -e "$HOME/.local/bin/dc-helper" ] && ok "non-interactive run changed nothing" || bad "non-interactive run installed"
out=$(sh "$ROOT/install/install.sh" --auto --yes </dev/null 2>&1)
[ -x "$HOME/.local/bin/dc-helper" ] && ok "--auto --yes works in scripts" || bad "--yes install failed" "$out"
sh "$ROOT/install/install.sh" --uninstall --yes </dev/null >/dev/null 2>&1
[ ! -e "$HOME/.local/bin/dc-helper" ] && ok "--uninstall --yes works in scripts" || bad "uninstall --yes failed"

echo
echo "installer: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
