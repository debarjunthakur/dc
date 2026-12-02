#!/usr/bin/env fish
# Tests for shell/hpt.fish. Usage: fish test/shell/test_hpt.fish
# Needs a built hpt-helper: set HPT_HELPER, or it builds one into a temp dir.
# Interactive cases need a pty and python3; they are skipped without one.

set -g HERE (cd (dirname (status filename)); and pwd)
set -g ROOT (cd $HERE/../..; and pwd)
set -g T (realpath (mktemp -d)) # macOS: /var is a symlink
set -g FISH (status fish-path)

if not set -q HPT_HELPER
    fish -c "cd $ROOT; and go build -o $T/hpt-helper ./cmd/hpt-helper"
    or begin
        echo "cannot build hpt-helper"
        exit 2
    end
    set -gx HPT_HELPER $T/hpt-helper
end
set -gx HPT_DATA_DIR $T/data
set -gx HPT_CONFIG_DIR $T/config
set -gx HPT_ROOTS $T/fx
set -gx XDG_CONFIG_HOME $T/xdg # no user configuration
# as over SSH: several folders can never open real tabs or windows while testing
set -gx SSH_CONNECTION test
set -e TMUX STY ZELLIJ

for d in work/alpha work/beta home/projects/gamma other/gamma code plain/deeper "with space/delta ü"
    mkdir -p "$T/fx/$d"
end
mkdir -p $T/notindexed $T/bin $T/config $T/data $T/xdg
$HPT_HELPER scan >/dev/null
mkdir $T/fx/plain/later # created after the scan: only reachable as a path

set -g LOG $T/runs.log
for c in code nano vi claude opencode codex agy extra
    printf '#!/bin/sh\necho "%s|$(pwd)|$*" >> "%s"\n' $c $LOG >$T/bin/$c
    chmod +x $T/bin/$c
end
set -gx PATH $T/bin $PATH

set -g pass 0
set -g fail 0
function ok
    set -g pass (math $pass + 1)
    printf '  ok   %s\n' $argv[1]
end
function bad
    set -g fail (math $fail + 1)
    printf '  FAIL %s\n       got: %s\n' $argv[1] "$argv[2]"
end
# check NAME EXPECTED ACTUAL...
function check
    set -l got (string join \n -- $argv[3..] | string collect) # keep several lines as one value
    if test "$argv[2]" = "$got"
        ok $argv[1]
    else
        bad $argv[1] "$got (expected $argv[2])"
    end
end
# has NAME SUBSTRING ACTUAL...
function has
    set -l got (string join \n -- $argv[3..])
    if string match -q -- "*$argv[2]*" "$got"
        ok $argv[1]
    else
        bad $argv[1] $got
    end
end
# in_shell SNIPPET: run in a fresh non-interactive fish, print stdout+stderr
function in_shell
    echo -n >$LOG
    cd $T/fx/plain
    $FISH --no-config -c "source $ROOT/shell/hpt.fish; $argv[1]" </dev/null 2>&1
end
function ran
    cat $LOG
end

set -l FX (realpath $T/fx)
set -l TT (realpath $T)
set -l alpha $FX/work/alpha
set -l beta $FX/work/beta

echo "== fish: navigation =="
check "hpt NAME with one match goes there" $FX/work/alpha (in_shell 'hpt alpha; pwd -P')[-1]
check "hpt matches case-insensitively" $beta (in_shell 'hpt BETA; pwd -P')[-1]
check "spaces and non-ASCII in the path" "$FX/with space/delta ü" (in_shell 'hpt "delta ü"; pwd -P')[-1]
check "hpt with no arguments goes home" (realpath $HOME) (in_shell 'hpt; pwd -P')[-1]
check "hpt cd .." $FX (in_shell 'hpt cd ..; pwd -P')[-1]
check "hpt .. is a literal path" $FX (in_shell 'hpt ..; pwd -P')[-1]
check "hpt ../.. is cd ../.." $TT (in_shell 'hpt ../..; pwd -P')[-1]
check "hpt - goes back like cd -" $FX/plain (in_shell 'hpt ..; hpt -; pwd -P')[-1]
check "quoted tilde goes home" (realpath $HOME) (in_shell 'hpt "~"; pwd -P')[-1]
check "path with a slash skips the index" $FX/plain/later (in_shell 'hpt ./later; pwd -P')[-1]
check "absolute path to an unindexed folder works" $TT/notindexed (in_shell "hpt $T/notindexed; pwd -P")[-1]
has "a bare name is never a relative path" "no folder named" (in_shell 'hpt later')
check "hpt code (no target) is the folder named code" $FX/code (in_shell 'hpt code; pwd -P')[-1]
check "unknown name fails" 1 (in_shell 'hpt nosuchfolder >/dev/null 2>&1; echo $status')[-1]

echo "== fish: several matches =="
set -l out (in_shell 'hpt gamma; pwd -P')
has "non-interactive: lists matches" "several folders match" $out
check "non-interactive multiple matches leave the folder unchanged" $FX/plain $out[-1]

echo "== fish: commands =="
in_shell 'hpt code alpha' >/dev/null
check "hpt code NAME runs in the target" "code|$alpha|." (ran)
set out (in_shell 'hpt code alpha; pwd -P')
check "hpt code NAME leaves the shell where it was" $FX/plain $out[-1]
for c in claude opencode codex agy
    in_shell "hpt $c alpha" >/dev/null
    check "hpt $c NAME starts it inside the target" "$c|$alpha|" (ran)
end
check "--cd changes directory without asking" $alpha (in_shell 'hpt --cd code alpha >/dev/null; pwd -P')[-1]
check "--no-cd leaves directory" $FX/plain (in_shell 'hpt code alpha --no-cd >/dev/null; pwd -P')[-1]
has "unknown command lists known commands" "unknown command 'frobnicate'" (in_shell 'hpt frobnicate alpha')
check "the tool's exit status is returned" 1 (in_shell 'hpt frobnicate alpha >/dev/null 2>&1; echo $status')[-1]
in_shell 'hpt code alpha beta' >/dev/null
check "hpt code A B opens each folder" "code|$alpha|."\n"code|$beta|." (ran)
in_shell 'hpt claude alpha beta' >/dev/null
check "hpt claude A B with no way to open tabs: one after another" "claude|$alpha|"\n"claude|$beta|" (ran)

echo "== fish: resume =="
in_shell 'hpt claude alpha; hpt resume alpha' >/dev/null
check "hpt resume NAME continues the last agent there" "claude|$alpha|--continue" (ran)[-1]
has "bare resume non-interactive lists recent folders" "work/alpha  (claude)" (in_shell 'hpt resume')

echo "== fish: ignore and update =="
mkdir -p $T/fx/junk/inside
$HPT_HELPER scan >/dev/null
in_shell 'hpt ignore JUNK' >/dev/null
check "hpt ignore NAME adds to the exclude file" JUNK (cat $T/config/exclude)
check "hpt ignore NAME drops the folder and its contents" "" ($HPT_HELPER query inside)
printf '#!/bin/sh\nwhile [ $# -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done\nprintf \'echo "installer $1 $HPT_INSTALL_DIR"\\n\' > "$out"\n' >$T/bin/curl
chmod +x $T/bin/curl
check "hpt --update runs the installer in update mode on hpt-helper's folder" "installer --update "(dirname $HPT_HELPER) (in_shell 'hpt --update')[-1]
printf '#!/bin/sh\nexit 22\n' >$T/bin/curl
has "hpt --update fails when the download fails" failed (in_shell 'hpt --update; or echo failed')
rm $T/bin/curl

echo "== fish: completion =="
check "completes folder names" alpha (in_shell 'complete -C "hpt al" | cut -f1')
has "completes commands" claude (in_shell 'complete -C "hpt cl" | cut -f1')
has "completes resume" resume (in_shell 'complete -C "hpt res" | cut -f1')
has "completes further folders" beta (in_shell 'complete -C "hpt claude alpha be" | cut -f1')
check "a name is listed once even if several folders share it" gamma (in_shell 'complete -C "hpt gam" | cut -f1')
has "completes directories after cd" "../" (in_shell 'complete -C "hpt cd ../"')

echo "== fish: init =="
check "hpt-helper init fish prints this function" 1 (count ($HPT_HELPER init fish | string match -r '^function hpt '))

echo "== fish: interactive (pty) =="
if command -q python3; and python3 -c 'import pty' 2>/dev/null
    set -gx TERM xterm
    function pty
        echo -n >$LOG
        cd $T/fx/plain
        python3 $HERE/pty_run.py $FISH "source $ROOT/shell/hpt.fish; $argv[1]" $argv[2..]
    end
    set -l first $FX/other/gamma
    set -l second $FX/home/projects/gamma
    check "picker: Down arrow" $second (pty 'hpt gamma; echo; pwd -P' 'raw:\x1b[B\r')[-1]
    check "picker: click" $second (pty 'hpt gamma; echo; pwd -P' 'raw:\x1b[<0;5;3M\x1b[<0;5;3m')[-1]
    check "picker: Esc cancels" $FX/plain (pty 'hpt gamma; echo; pwd -P' 'raw:\x1b')[-1]
    set -gx TERM dumb
    check "numbered prompt (TERM=dumb)" $second (pty 'hpt gamma; pwd -P' 2)[-1]
    set -gx TERM xterm
    check "y after hpt code NAME changes directory" $alpha (pty 'hpt code alpha; pwd -P' y)[-1]
    check "Enter leaves the directory" $FX/plain (pty 'hpt code alpha; pwd -P' '')[-1]
    check "remember with y" $second (pty 'hpt code gamma; hpt --cd code gamma; echo; pwd -P' 'raw:j\r' y n)[-1]
else
    echo "  skipped: needs python3 with the pty module (Linux/macOS)"
end

rm -rf $T
echo
echo "fish: $pass passed, $fail failed"
test $fail -eq 0
