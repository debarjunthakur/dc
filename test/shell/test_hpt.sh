#!/usr/bin/env bash
# Tests for shell/hpt.sh. Usage: test/shell/test_hpt.sh bash|zsh
# Needs a built hpt-helper: set HPT_HELPER, or it builds one into a temp dir.
# Interactive cases (y/n question, picker) need a pty and python3; they are skipped without one.
set -u
SH=${1:-bash}
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

norm() { (cd "$1" 2>/dev/null && { pwd -W 2>/dev/null || pwd; }); }
EXE=""; case $(uname -s) in MINGW*|MSYS*|CYGWIN*) EXE=.exe ;; esac

if [ -z "${HPT_HELPER:-}" ]; then
  (cd "$ROOT" && go build -o "$T/hpt-helper$EXE" ./cmd/hpt-helper) || { echo "cannot build hpt-helper"; exit 2; }
  HPT_HELPER=$T/hpt-helper$EXE
fi
export HPT_HELPER HPT_DATA_DIR=$T/data HPT_CONFIG_DIR=$T/config HPT_ROOTS=$T/fx
mkdir -p "$T"/fx/{work/alpha,work/beta,home/projects/gamma,other/gamma,code,plain/deeper} "$T/notindexed" "$T/bin" "$T/config"
mkdir -p "$T"/fx/many/m{01,02,03,04,05,06,07,08,09,10,11,12}/delta
mkdir "$T/data"
"$HPT_HELPER" scan >/dev/null
mkdir "$T/fx/plain/later" # created after the scan: only reachable as a path

# Stub editors record where they ran and with which arguments.
LOG=$T/runs.log
for c in code nano vi claude opencode codex agy extra; do
  printf '#!/bin/sh\necho "%s|$(pwd)|$*" >> "%s"\n' "$c" "$LOG" > "$T/bin/$c"
  chmod +x "$T/bin/$c"
done
export PATH="$T/bin:$PATH"
# as over SSH: several folders can never open real tabs or windows while testing
export SSH_CONNECTION=test
unset TMUX STY ZELLIJ

pass=0; fail=0
ok()   { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  FAIL %s\n       got: %s\n' "$1" "$2"; }
# check NAME EXPECTED ACTUAL
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$3 (expected $2)"; fi; }
# in_shell SNIPPET: run in a fresh non-interactive shell (stdin is not a terminal), print stdout+stderr
in_shell() { : > "$LOG"; (cd "$T/fx/plain" && "$SH" -c ". '$ROOT/shell/hpt.sh'; $1" </dev/null 2>&1); }

echo "== $SH: navigation =="
FX=$(norm "$T/fx")
TT=$(norm "$T")
check "hpt NAME with one match goes there" "$FX/work/alpha" "$(in_shell 'hpt alpha; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt matches case-insensitively" "$FX/work/beta" "$(in_shell 'hpt BETA; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt with no arguments goes home" "$(norm "$HOME")" "$(in_shell 'hpt; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt cd .." "$FX" "$(in_shell 'hpt cd ..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt cd ../.." "$TT" "$(in_shell 'hpt cd ../..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt .. is a literal path" "$FX" "$(in_shell 'hpt ..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt ../.. is cd ../.." "$TT" "$(in_shell 'hpt ../..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt ~ goes home" "$(norm "$HOME")" "$(in_shell 'hpt ~; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt - goes back like cd -" "$FX/plain" "$(in_shell 'hpt ..; hpt -; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt -P .. passes the option to cd (symlinks resolved)" "$(cd "$FX" && pwd -P)" "$(in_shell 'hpt -P ..; pwd -P' | tail -1)"
check "hpt -- .. like cd -- .." "$FX" "$(in_shell 'hpt -- ..; pwd -W 2>/dev/null || pwd' | tail -1)"
check "hpt . stays put" "$FX/plain" "$(in_shell 'hpt .; pwd -W 2>/dev/null || pwd' | tail -1)"
check "path with a slash skips the index" "$FX/plain/later" "$(in_shell 'hpt ./later; pwd -W 2>/dev/null || pwd' | tail -1)"
check "absolute path to an unindexed folder works" "$(norm "$T/notindexed")" "$(in_shell "hpt '$T/notindexed'; pwd -W 2>/dev/null || pwd" | tail -1)"
check "tilde goes home" "$(norm "$HOME")" "$(in_shell "hpt '~'; pwd -W 2>/dev/null || pwd" | tail -1)"
check "a bare name is never treated as a relative path" "no folder named" "$(in_shell 'hpt later' | grep -o 'no folder named' | head -1)"
check "hpt code (no target) is the folder named code" "$FX/code" "$(in_shell 'hpt code; pwd -W 2>/dev/null || pwd' | tail -1)"
check "unknown name fails" "1" "$(in_shell 'hpt nosuchfolder >/dev/null 2>&1; echo $?' | tail -1)"

echo "== $SH: several matches =="
out=$(in_shell 'hpt gamma; pwd -W 2>/dev/null || pwd')
case $out in *"several folders match"*) ok "non-interactive: lists matches, no picker" ;; *) bad "non-interactive multiple matches" "$out" ;; esac
check "non-interactive multiple matches leave the folder unchanged" "$FX/plain" "$(echo "$out" | tail -1)"

echo "== $SH: commands =="
in_shell 'hpt code alpha' >/dev/null
check "hpt code NAME runs in the target" "code|$(cd "$T/fx/work/alpha" && pwd)|." "$(cat "$LOG")"
out=$(in_shell 'hpt code alpha; pwd -W 2>/dev/null || pwd')
check "hpt code NAME leaves the shell where it was" "$FX/plain" "$(echo "$out" | tail -1)"
case $out in *"Do you want"*) bad "non-interactive run must not ask" "$out" ;; *) ok "non-interactive run never asks" ;; esac
in_shell 'hpt nano .' >/dev/null;  check "hpt nano . runs in the current folder" "nano|$(cd "$T/fx/plain" && pwd)|" "$(cat "$LOG")"
in_shell 'hpt vi .' >/dev/null;    check "hpt vi . runs in the current folder" "vi|$(cd "$T/fx/plain" && pwd)|" "$(cat "$LOG")"
in_shell 'hpt code .' >/dev/null;  check "hpt code . runs in the current folder" "code|$(cd "$T/fx/plain" && pwd)|." "$(cat "$LOG")"
in_shell 'hpt code ../work/alpha' >/dev/null
check "hpt code PATH runs in that path" "code|$(cd "$T/fx/work/alpha" && pwd)|." "$(cat "$LOG")"
for c in claude opencode codex agy; do
  in_shell "hpt $c alpha" >/dev/null
  check "hpt $c NAME starts it inside the target" "$c|$(cd "$T/fx/work/alpha" && pwd)|" "$(cat "$LOG")"
done
check "--cd changes directory without asking" "$FX/work/alpha" "$(in_shell 'hpt --cd code alpha >/dev/null; pwd -W 2>/dev/null || pwd' | tail -1)"
check "--no-cd leaves directory" "$FX/plain" "$(in_shell 'hpt code alpha --no-cd >/dev/null; pwd -W 2>/dev/null || pwd' | tail -1)"
out=$(in_shell 'hpt frobnicate alpha')
case $out in *"unknown command 'frobnicate'"*"cd ignore code nano vi claude opencode"*) ok "unknown command lists known commands" ;; *) bad "unknown command message" "$out" ;; esac
check "unknown command exits non-zero" "1" "$(in_shell 'hpt frobnicate alpha >/dev/null 2>&1; echo $?' | tail -1)"
in_shell 'hpt code alpha beta' >/dev/null
check "hpt code A B opens each folder" "code|$(cd "$T/fx/work/alpha" && pwd)|.
code|$(cd "$T/fx/work/beta" && pwd)|." "$(cat "$LOG")"
in_shell 'hpt claude alpha beta' >/dev/null
check "hpt claude A B with no way to open tabs: one after another" "claude|$(cd "$T/fx/work/alpha" && pwd)|
claude|$(cd "$T/fx/work/beta" && pwd)|" "$(cat "$LOG")"
check "works in a shell with set -eu (a failed command still reports its status)" "after 0 1" "$(in_shell 'set -eu; hpt code alpha >/dev/null; a=$?; b=0; hpt nosuchfolder >/dev/null 2>&1 || b=$?; echo "after $a $b"' | tail -1)"
check "several folders leave this shell where it was" "$FX/plain" "$(in_shell 'hpt claude alpha beta >/dev/null 2>&1; pwd -W 2>/dev/null || pwd' | tail -1)"
check "--cd with several folders is an error" "1" "$(in_shell 'hpt --cd code alpha beta >/dev/null 2>&1; echo $?' | tail -1)"
in_shell 'hpt claude alpha nosuchfolder' >/dev/null
check "one folder not found: nothing is opened" "" "$(cat "$LOG")"
printf '# my commands\nextra\nnano=-l\nemptyargs=\n' > "$T/config/commands"
in_shell 'hpt extra alpha' >/dev/null
check "commands file adds a command (default arg .)" "extra|$(cd "$T/fx/work/alpha" && pwd)|." "$(cat "$LOG")"
in_shell 'hpt nano alpha' >/dev/null
check "commands file can override arguments" "nano|$(cd "$T/fx/work/alpha" && pwd)|-l" "$(cat "$LOG")"
rm "$T/config/commands"

echo "== $SH: resume =="
in_shell 'hpt claude alpha; hpt resume alpha' >/dev/null
check "hpt resume NAME continues the last agent there" "claude|$(cd "$T/fx/work/alpha" && pwd)|--continue" "$(tail -1 "$LOG")"
in_shell 'hpt codex alpha; hpt code alpha; hpt resume alpha' >/dev/null
check "an editor does not replace the recorded agent" "codex|$(cd "$T/fx/work/alpha" && pwd)|resume --last" "$(tail -1 "$LOG")"
check "resume with --cd goes there too" "$FX/work/alpha" "$(in_shell 'hpt resume alpha --cd >/dev/null; pwd -W 2>/dev/null || pwd' | tail -1)"
out=$(in_shell 'hpt resume code; echo $?')
case $out in *"no agent recorded"*1) ok "non-interactive resume without a record is an error" ;; *) bad "resume without record" "$out" ;; esac
out=$(in_shell 'hpt resume')
case $out in *"work/alpha  (codex)"*|*'work\alpha  (codex)'*) ok "bare resume non-interactive lists recent folders" ;; *) bad "bare resume list" "$out" ;; esac
printf '#!/bin/sh\nexit 4\n' > "$T/bin/codex"
out=$(in_shell 'hpt resume alpha; echo "rc=$?"')
case $out in *"To start fresh: hpt codex alpha"*"rc=4") ok "a failed resume says how to start fresh and passes the status on" ;; *) bad "failed resume" "$out" ;; esac
printf '#!/bin/sh\necho "codex|$(pwd)|$*" >> "%s"\n' "$LOG" > "$T/bin/codex"

if command -v tmux >/dev/null 2>&1; then
  echo "== $SH: tmux =="
  : > "$LOG"
  export TMUX_TMPDIR=$T/tmux
  mkdir -p "$TMUX_TMPDIR"
  tmux -f /dev/null new-session -d -s hpt-test -x 200 -y 50 "$SH -c \". '$ROOT/shell/hpt.sh'; hpt claude alpha beta; sleep 20\""
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ "$(wc -l < "$LOG")" -ge 2 ] && break; sleep 0.3; done
  check "inside tmux: a window per folder, each in its folder" "claude|$(cd "$T/fx/work/alpha" && pwd)|
claude|$(cd "$T/fx/work/beta" && pwd)|" "$(sort "$LOG")"
  sleep 1
  check "the windows stay open after the tool exits" "3" "$(tmux list-windows -t hpt-test | wc -l | tr -d ' ')"
  tmux kill-server
  unset TMUX_TMPDIR
fi

echo "== $SH: ignore =="
mkdir -p "$T/fx/junk/inside"
"$HPT_HELPER" scan >/dev/null
in_shell 'hpt ignore JUNK' >/dev/null
check "hpt ignore NAME adds to the exclude file" "JUNK" "$(cat "$T/config/exclude")"
check "hpt ignore NAME drops the folder and its contents" "" "$("$HPT_HELPER" query inside)"
check "hpt ignore with a path fails" "1" "$(in_shell 'hpt ignore a/b >/dev/null 2>&1; echo $?' | tail -1)"

echo "== $SH: update =="
if [ -n "$EXE" ]; then # Windows: the PowerShell installer does it; a function stands in for powershell.exe
  out=$(in_shell 'powershell.exe() { echo "$HPT_INSTALL_DIR|$*"; }; hpt --update')
  case $out in "$(cygpath -w "$(dirname "$HPT_HELPER")")|"*"/install/install.ps1"*"-Update") ok "hpt --update runs the PowerShell installer on hpt-helper's folder" ;; *) bad "update on Windows" "$out" ;; esac
  check "hpt --update reports a failed PowerShell update" "failed" "$(in_shell 'powershell.exe() { return 1; }; hpt --update >/dev/null 2>&1 || echo failed' | tail -1)"
else
# a fake curl stands in for GitHub: the "installer" records how it was run
cat > "$T/bin/curl" <<'EOF'
#!/bin/sh
while [ $# -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done
printf 'echo "installer $1 $HPT_INSTALL_DIR"\n' > "$out"
EOF
chmod +x "$T/bin/curl"
check "hpt --update runs the installer in update mode on hpt-helper's folder" "installer --update $(dirname "$HPT_HELPER")" "$(in_shell 'hpt --update' | tail -1)"
printf '#!/bin/sh\nexit 22\n' > "$T/bin/curl"
check "hpt --update fails when the download fails" "failed" "$(in_shell 'hpt --update >/dev/null 2>&1 || echo failed' | tail -1)"
rm "$T/bin/curl"
fi

echo "== $SH: interactive (pty) =="
if command -v python3 >/dev/null 2>&1 && python3 -c 'import pty' 2>/dev/null; then
  export TERM=xterm
  pty() { : > "$LOG"; (cd "$T/fx/plain" && python3 "$HERE/pty_run.py" "$SH" ". '$ROOT/shell/hpt.sh'; $1" "${@:2}"); }
  # keys NAME FOLDER INPUT: type INPUT (escapes allowed) into the picker and see where the shell ends up
  keys() { check "$1" "$2" "$(pty 'hpt gamma; echo; pwd' "raw:$3" | lastline)"; }
  lastline() { tail -1 | tr -d '\r'; }
  check "y after hpt code NAME changes directory" "$FX/work/alpha" "$(pty 'hpt code alpha; pwd' 'y' | lastline)"
  check "n leaves the directory" "$FX/plain" "$(pty 'hpt code alpha; pwd' 'n' | lastline)"
  check "Enter leaves the directory" "$FX/plain" "$(pty 'hpt code alpha; pwd' '' | lastline)"
  check "the editor still ran before the question" "code" "$(cut -d'|' -f1 "$LOG")"
  case $(pty 'hpt code alpha; pwd' 'n') in *"Do you want that location opened in this shell session as well? [y/N]"*) ok "question text" ;; *) bad "question text" "missing" ;; esac
  case $(pty 'hpt nano .; pwd') in *"Do you want"*) bad "no question when the target is the current folder" "asked" ;; *) ok "no question when the target is the current folder" ;; esac
  check "--cd does not ask" "$FX/work/alpha" "$(pty 'hpt --cd code alpha; pwd' | lastline)"
  check "numbered prompt (TERM=dumb): choose 2" "$FX/home/projects/gamma" "$(TERM=dumb pty 'hpt gamma; pwd' '2' | lastline)"
  check "numbered prompt (TERM=dumb): Enter cancels" "$FX/plain" "$(TERM=dumb pty 'hpt gamma; pwd' '' | lastline)"
  check "numbered prompt (TERM=dumb): invalid input cancels" "$FX/plain" "$(TERM=dumb pty 'hpt gamma; pwd' '9' | lastline)"
  first=$FX/other/gamma second=$FX/home/projects/gamma
  keys "picker: Enter takes the highlighted row" "$first" '\r'
  keys "picker: Down arrow" "$second" '\x1b[B\r'
  keys "picker: Down then Up" "$first" '\x1b[B\x1b[A\r'
  keys "picker: j" "$second" 'j\r'
  keys "picker: number key" "$second" '2\r'
  keys "picker: mouse wheel" "$second" '\x1b[<65;1;1M\r'
  keys "picker: left click on a row" "$second" '\x1b[<0;5;3M\x1b[<0;5;3m'
  keys "picker: click with the older mouse report" "$second" '\x1b[M $#\x1b[M#$#'
  keys "picker: Esc cancels" "$FX/plain" '\x1b'
  keys "picker: q cancels" "$FX/plain" 'q'
  check "picker: number keys past 9" "$FX/many/m12/delta" "$(pty 'hpt delta; echo; pwd' 'raw:12\r' | lastline)"
  out=$(pty 'hpt gamma; echo; stty -a' 'raw:q')
  case $out in *"?1049h"*"?1000h"*"?1000l"*"?1049l"*) ok "picker: leaves the alternate screen and mouse mode" ;; *) bad "screen not restored" "$out" ;; esac
  case $out in *-icanon*|*" -echo "*) bad "terminal left in raw mode" "$out" ;; *) ok "picker: terminal back to normal" ;; esac
  case $(pty 'x=$(hpt code gamma); printf "[%s]" "$x"' 'raw:\r' 'n' 'n') in *"[]"*) ok "picker draws on the terminal, never on captured stdout" ;; *) bad "picker wrote to stdout" ;; esac
  check "'every time? y' opens that folder without asking again" "$second" "$(pty 'hpt code gamma; hpt --cd code gamma; echo; pwd' 'raw:j\r' 'y' 'n' | lastline)"
  case $(pty 'hpt --no-cd code gamma') in *"remembered; to choose again: hpt code gamma --no-default"*) ok "says it used the remembered folder" ;; *) bad "no remembered message" ;; esac
  check "--no-default shows the list again" "$first" "$(pty 'hpt --cd code gamma --no-default; echo; pwd' 'raw:\r' 'n' | lastline)"
  check "bare hpt resume picks a recent folder and goes there on y" "$FX/work/beta" "$(pty 'hpt claude beta >/dev/null; hpt resume; echo; pwd' 'n' 'raw:\r' 'y' | lastline)"
  check "bare resume ran the resume command" "claude|$(cd "$T/fx/work/beta" && pwd)|--continue" "$(tail -1 "$LOG")"
  out=$(cd "$T/fx/plain" && python3 "$HERE/pty_run.py" "$SH" -i ". '$ROOT/shell/hpt.sh'" "cd '$T/fx/plain'" "hpt gamma" $'\x03' 'echo "NOW=$(pwd)"' "exit" | tr -d '\r' | grep -ao 'NOW=/[^[:cntrl:]]*' | tail -1)
  check "picker: Ctrl-C cancels, shell stays put" "NOW=$T/fx/plain" "$out"
  printf '#!/bin/sh\necho fzf-was-run >> "%s"\n' "$LOG" > "$T/bin/fzf"; chmod +x "$T/bin/fzf"
  keys "picker is the same with fzf installed" "$second" 'j\r'
  check "fzf is not used" "" "$(cat "$LOG")"
  rm "$T/bin/fzf"
else
  echo "  skipped: needs python3 with the pty module (Linux/macOS)"
fi

echo "== $SH: completion =="
out=$(in_shell 'hpt_names() { _hpt_names "$1"; }; hpt_names al')
check "name completion lists matching folders" "alpha" "$out"
check "completion is case-insensitive and unique" "gamma" "$(in_shell '_hpt_names GAM')"

case $SH in *zsh) is_zsh=1 ;; *) is_zsh= ;; esac
if [ -z "$is_zsh" ]; then
  out=$(in_shell 'COMP_WORDS=(hpt al); COMP_CWORD=1; _hpt_complete_bash; printf "%s
" "${COMPREPLY[@]}"')
  check "bash Tab completion offers matching folder names" "alpha" "$out"
  out=$(in_shell 'COMP_WORDS=(hpt co); COMP_CWORD=1; _hpt_complete_bash; printf "%s
" "${COMPREPLY[@]}" | sort | tr "
" " "')
  check "bash Tab completion offers commands and folders" "code code codex " "$out"
  out=$(in_shell 'COMP_WORDS=(hpt cd ../); COMP_CWORD=2; _hpt_complete_bash; printf "%s
" "${COMPREPLY[@]}" | head -1')
  case $out in ../*) ok "bash Tab completion after cd completes paths" ;; *) bad "cd path completion" "$out" ;; esac
  check "bash completion is registered for hpt" "complete -o nospace -F _hpt_complete_bash hpt" "$(in_shell 'complete -p hpt')"
else
  out=$(in_shell 'autoload -Uz compinit && compinit -u -D 2>/dev/null; . "'"$ROOT"'/shell/hpt.sh"; print -r -- "$_comps[hpt]"')
  check "zsh completion is registered with compdef" "_hpt_complete_zsh" "$out"
  out=$(in_shell '. "'"$ROOT"'/shell/hpt.sh"; autoload -Uz compinit && compinit -u -D 2>/dev/null; print -r -- "${precmd_functions[(r)_hpt_register_compdef]}"')
  check "zsh: registration waits for compinit when it has not run yet" "_hpt_register_compdef" "$out"
fi

echo
echo "$SH: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
