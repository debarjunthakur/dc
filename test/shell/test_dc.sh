#!/usr/bin/env bash
# Tests for shell/dc.sh. Usage: test/shell/test_dc.sh bash|zsh
# Needs a built dc-helper: set DC_HELPER, or it builds one into a temp dir.
# Interactive cases (y/n question, picker) need a pty and python3; they are skipped without one.
set -u
SH=${1:-bash}
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

norm() { (cd "$1" 2>/dev/null && { pwd -W 2>/dev/null || pwd; }); }
EXE=""; case $(uname -s) in MINGW*|MSYS*|CYGWIN*) EXE=.exe ;; esac

if [ -z "${DC_HELPER:-}" ]; then
  (cd "$ROOT" && go build -o "$T/dc-helper$EXE" ./cmd/dc-helper) || { echo "cannot build dc-helper"; exit 2; }
  DC_HELPER=$T/dc-helper$EXE
fi
export DC_HELPER DC_DATA_DIR=$T/data DC_CONFIG_DIR=$T/config DC_ROOTS=$T/fx
mkdir -p "$T"/fx/{work/alpha,work/beta,home/projects/gamma,other/gamma,code,plain/deeper} "$T/notindexed" "$T/bin" "$T/config"
mkdir "$T/data"
"$DC_HELPER" scan >/dev/null
mkdir "$T/fx/plain/later" # created after the scan: only reachable as a path

# Stub editors record where they ran and with which arguments.
LOG=$T/runs.log
for c in code nano vi claude opencode codex agy extra; do
  printf '#!/bin/sh\necho "%s|$(pwd)|$*" >> "%s"\n' "$c" "$LOG" > "$T/bin/$c"
  chmod +x "$T/bin/$c"
done
export PATH="$T/bin:$PATH"

pass=0; fail=0
ok()   { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  FAIL %s\n       got: %s\n' "$1" "$2"; }
# check NAME EXPECTED ACTUAL
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$3 (expected $2)"; fi; }
# in_shell SNIPPET: run in a fresh non-interactive shell (stdin is not a terminal), print stdout+stderr
in_shell() { : > "$LOG"; (cd "$T/fx/plain" && "$SH" -c ". '$ROOT/shell/dc.sh'; $1" </dev/null 2>&1); }

echo "== $SH: navigation =="
FX=$(norm "$T/fx")
TT=$(norm "$T")
check "dc NAME with one match goes there" "$FX/work/alpha" "$(in_shell 'dc alpha; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc matches case-insensitively" "$FX/work/beta" "$(in_shell 'dc BETA; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc with no arguments goes home" "$(norm "$HOME")" "$(in_shell 'dc; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc cd .." "$FX" "$(in_shell 'dc cd ..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc cd ../.." "$TT" "$(in_shell 'dc cd ../..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc .. is a literal path" "$FX" "$(in_shell 'dc ..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc ../.. is cd ../.." "$TT" "$(in_shell 'dc ../..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc ~ goes home" "$(norm "$HOME")" "$(in_shell 'dc ~; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc - goes back like cd -" "$FX/plain" "$(in_shell 'dc ..; dc -; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc -P .. passes the option to cd (symlinks resolved)" "$(cd "$FX" && pwd -P)" "$(in_shell 'dc -P ..; pwd -P' | tail -1)"
check "dc -- .. like cd -- .." "$FX" "$(in_shell 'dc -- ..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "dc . stays put" "$FX/plain" "$(in_shell 'dc .; pwd -W 2>/dev/null || pwd' | tail -1)"
check "path with a slash skips the index" "$FX/plain/later" "$(in_shell 'dc ./later; pwd -W 2>/dev/null || pwd' | tail -1)"
check "absolute path to an unindexed folder works" "$(norm "$T/notindexed")" "$(in_shell "dc '$T/notindexed'; pwd -W 2>/dev/null || pwd" | tail -1)"
check "tilde goes home" "$(norm "$HOME")" "$(in_shell "dc '~'; pwd -W 2>/dev/null || pwd" | tail -1)"
check "a bare name is never treated as a relative path" "no folder named" "$(in_shell 'dc later' | grep -o 'no folder named' | head -1)"
check "dc code (no target) is the folder named code" "$FX/code" "$(in_shell 'dc code; pwd -W 2>/dev/null || pwd' | tail -1)"
check "unknown name fails" "1" "$(in_shell 'dc nosuchfolder >/dev/null 2>&1; echo $?' | tail -1)"

echo "== $SH: several matches =="
out=$(in_shell 'dc gamma; pwd -W 2>/dev/null || pwd')
case $out in *"several folders match"*) ok "non-interactive: lists matches, no picker" ;; *) bad "non-interactive multiple matches" "$out" ;; esac
check "non-interactive multiple matches leave the folder unchanged" "$FX/plain" "$(echo "$out" | tail -1)"

echo "== $SH: commands =="
in_shell 'dc code alpha' >/dev/null
check "dc code NAME runs in the target" "code|$(cd "$T/fx/work/alpha" && pwd)|." "$(cat "$LOG")"
out=$(in_shell 'dc code alpha; pwd -W 2>/dev/null || pwd')
check "dc code NAME leaves the shell where it was" "$FX/plain" "$(echo "$out" | tail -1)"
case $out in *"Do you want"*) bad "non-interactive run must not ask" "$out" ;; *) ok "non-interactive run never asks" ;; esac
in_shell 'dc nano .' >/dev/null;  check "dc nano . runs in the current folder" "nano|$(cd "$T/fx/plain" && pwd)|" "$(cat "$LOG")"
in_shell 'dc vi .' >/dev/null;    check "dc vi . runs in the current folder" "vi|$(cd "$T/fx/plain" && pwd)|" "$(cat "$LOG")"
in_shell 'dc code .' >/dev/null;  check "dc code . runs in the current folder" "code|$(cd "$T/fx/plain" && pwd)|." "$(cat "$LOG")"
in_shell 'dc code ../work/alpha' >/dev/null
check "dc code PATH runs in that path" "code|$(cd "$T/fx/work/alpha" && pwd)|." "$(cat "$LOG")"
for c in claude opencode codex agy; do
  in_shell "dc $c alpha" >/dev/null
  check "dc $c NAME starts it inside the target" "$c|$(cd "$T/fx/work/alpha" && pwd)|" "$(cat "$LOG")"
done
check "--cd changes directory without asking" "$FX/work/alpha" "$(in_shell 'dc --cd code alpha >/dev/null; pwd -W 2>/dev/null || pwd' | tail -1)"
check "--no-cd leaves directory" "$FX/plain" "$(in_shell 'dc code alpha --no-cd >/dev/null; pwd -W 2>/dev/null || pwd' | tail -1)"
out=$(in_shell 'dc frobnicate alpha')
case $out in *"unknown command 'frobnicate'"*"cd ignore code nano vi claude opencode"*) ok "unknown command lists known commands" ;; *) bad "unknown command message" "$out" ;; esac
check "unknown command exits non-zero" "1" "$(in_shell 'dc frobnicate alpha >/dev/null 2>&1; echo $?' | tail -1)"
check "too many arguments is an error" "1" "$(in_shell 'dc code alpha beta >/dev/null 2>&1; echo $?' | tail -1)"
printf '# my commands\nextra\nnano=-l\nemptyargs=\n' > "$T/config/commands"
in_shell 'dc extra alpha' >/dev/null
check "commands file adds a command (default arg .)" "extra|$(cd "$T/fx/work/alpha" && pwd)|." "$(cat "$LOG")"
in_shell 'dc nano alpha' >/dev/null
check "commands file can override arguments" "nano|$(cd "$T/fx/work/alpha" && pwd)|-l" "$(cat "$LOG")"
rm "$T/config/commands"

echo "== $SH: ignore =="
mkdir -p "$T/fx/junk/inside"
"$DC_HELPER" scan >/dev/null
in_shell 'dc ignore JUNK' >/dev/null
check "dc ignore NAME adds to the exclude file" "JUNK" "$(cat "$T/config/exclude")"
check "dc ignore NAME drops the folder and its contents" "" "$("$DC_HELPER" query inside)"
check "dc ignore with a path fails" "1" "$(in_shell 'dc ignore a/b >/dev/null 2>&1; echo $?' | tail -1)"

echo "== $SH: update =="
# a fake curl stands in for GitHub: the "installer" records how it was run
cat > "$T/bin/curl" <<'EOF'
#!/bin/sh
while [ $# -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done
printf 'echo "installer $1 $DC_INSTALL_DIR"\n' > "$out"
EOF
chmod +x "$T/bin/curl"
check "dc --update runs the installer in update mode on dc-helper's folder" "installer --update $(dirname "$DC_HELPER")" "$(in_shell 'dc --update' | tail -1)"
printf '#!/bin/sh\nexit 22\n' > "$T/bin/curl"
check "dc --update fails when the download fails" "failed" "$(in_shell 'dc --update >/dev/null 2>&1 || echo failed' | tail -1)"
rm "$T/bin/curl"

echo "== $SH: interactive (pty) =="
if command -v python3 >/dev/null 2>&1 && python3 -c 'import pty' 2>/dev/null; then
  pty() { : > "$LOG"; (cd "$T/fx/plain" && python3 "$HERE/pty_run.py" "$SH" ". '$ROOT/shell/dc.sh'; $1" "${@:2}"); }
  lastline() { tail -1 | tr -d '\r'; }
  check "y after dc code NAME changes directory" "$FX/work/alpha" "$(pty 'dc code alpha; pwd' 'y' | lastline)"
  check "n leaves the directory" "$FX/plain" "$(pty 'dc code alpha; pwd' 'n' | lastline)"
  check "Enter leaves the directory" "$FX/plain" "$(pty 'dc code alpha; pwd' '' | lastline)"
  check "the editor still ran before the question" "code" "$(cut -d'|' -f1 "$LOG")"
  case $(pty 'dc code alpha; pwd' 'n') in *"Do you want that location opened in this shell session as well? [y/N]"*) ok "question text" ;; *) bad "question text" "missing" ;; esac
  case $(pty 'dc nano .; pwd') in *"Do you want"*) bad "no question when the target is the current folder" "asked" ;; *) ok "no question when the target is the current folder" ;; esac
  check "--cd does not ask" "$FX/work/alpha" "$(pty 'dc --cd code alpha; pwd' | lastline)"
  check "picker: choose 2 (shallower match is listed first)" "$FX/home/projects/gamma" "$(pty 'dc gamma; pwd' '2' | lastline)"
  check "picker: Enter cancels" "$FX/plain" "$(pty 'dc gamma; pwd' '' | lastline)"
  check "picker: invalid input cancels" "$FX/plain" "$(pty 'dc gamma; pwd' '9' | lastline)"
  out=$(cd "$T/fx/plain" && python3 "$HERE/pty_run.py" "$SH" -i ". '$ROOT/shell/dc.sh'" "cd '$T/fx/plain'" "dc gamma" $'\x03' 'echo "NOW=$(pwd)"' "exit" | tr -d '\r' | grep -a '^NOW=' | tail -1)
  check "picker: Ctrl-C cancels, shell stays put" "NOW=$T/fx/plain" "$out"
  printf '#!/bin/sh\nhead -n 2 | tail -n 1\n' > "$T/bin/fzf"; chmod +x "$T/bin/fzf"
  check "picker uses fzf when installed" "$FX/home/projects/gamma" "$(pty 'dc gamma; pwd' | lastline)"
  rm "$T/bin/fzf"
else
  echo "  skipped: needs python3 with the pty module (Linux/macOS)"
fi

echo "== $SH: completion =="
out=$(in_shell 'dc_names() { _dc_names "$1"; }; dc_names al')
check "name completion lists matching folders" "alpha" "$out"
check "completion is case-insensitive and unique" "gamma" "$(in_shell '_dc_names GAM')"

if [ "$SH" = bash ]; then
  out=$(in_shell 'COMP_WORDS=(dc al); COMP_CWORD=1; _dc_complete_bash; printf "%s
" "${COMPREPLY[@]}"')
  check "bash Tab completion offers matching folder names" "alpha" "$out"
  out=$(in_shell 'COMP_WORDS=(dc co); COMP_CWORD=1; _dc_complete_bash; printf "%s
" "${COMPREPLY[@]}" | sort | tr "
" " "')
  check "bash Tab completion offers commands and folders" "code code codex " "$out"
  out=$(in_shell 'COMP_WORDS=(dc cd ../); COMP_CWORD=2; _dc_complete_bash; printf "%s
" "${COMPREPLY[@]}" | head -1')
  case $out in ../*) ok "bash Tab completion after cd completes paths" ;; *) bad "cd path completion" "$out" ;; esac
  check "bash completion is registered for dc" "complete -o nospace -F _dc_complete_bash dc" "$(in_shell 'complete -p dc')"
else
  out=$(in_shell 'autoload -Uz compinit && compinit -u -D 2>/dev/null; . "'"$ROOT"'/shell/dc.sh"; print -r -- "$_comps[dc]"')
  check "zsh completion is registered with compdef" "_dc_complete_zsh" "$out"
  out=$(in_shell '. "'"$ROOT"'/shell/dc.sh"; autoload -Uz compinit && compinit -u -D 2>/dev/null; print -r -- "${precmd_functions[(r)_dc_register_compdef]}"')
  check "zsh: registration waits for compinit when it has not run yet" "_dc_register_compdef" "$out"
fi

echo
echo "$SH: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
