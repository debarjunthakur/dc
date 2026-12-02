# hpt (fish). Source this file, or let the installer put it in conf.d.
#   hpt NAME            go to the folder called NAME
#   hpt COMMAND TARGET  run COMMAND (code, claude, opencode, ...: hpt-helper commands) in TARGET
#   hpt resume [NAME]   go on with the last agent session there
#   hpt --update        update hpt to the latest release
#   hpt ignore NAME     never index folders called NAME
#   hpt PATH            same as cd PATH (hpt .., hpt -, hpt ~/x; "hpt cd PATH" also works)
# It is a function because only the shell itself can change its own directory.

function _hpt_helper
    set -l helper hpt-helper
    set -q HPT_HELPER; and set helper $HPT_HELPER
    command $helper $argv
end

# Path-like targets are literal paths: the shell's own cd handles them.
function _hpt_is_path
    switch "x$argv[1]"
        case 'x.' 'x..' 'x~' 'x~/*' 'x*/*' 'x*\\*'
            return 0
    end
    return 1
end

# hpt --update: run the installer's update mode on the folder hpt-helper is in.
function _hpt_update
    set -l name hpt-helper
    set -q HPT_HELPER; and set name $HPT_HELPER
    set -l helper (command -s $name)
    if test -z "$helper"
        echo "hpt: cannot find hpt-helper" >&2
        return 1
    end
    set -l base https://raw.githubusercontent.com/debarjunthakur/hpt/main/install
    if string match -qr '^(MINGW|MSYS|CYGWIN)' -- (command uname -s)
        # on Windows the PowerShell installer owns the programs
        env HPT_INSTALL_DIR=(command cygpath -w (command dirname $helper)) powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm $base/install.ps1))) -Update"
        return
    end
    set -l tmp (command mktemp); or return 1
    # download completely before running, so a broken connection never runs half a script
    if command -q curl
        command curl -fsSL -o $tmp $base/install.sh
    else
        command wget -q -O $tmp $base/install.sh
    end
    and env HPT_INSTALL_DIR=(command dirname $helper) sh $tmp --update
    set -l rc $status
    command rm -f $tmp
    test $rc -eq 0; or echo "hpt: update failed" >&2
    return $rc
end

function hpt --description 'go to a project folder, or open a tool in it'
    set -l flags
    set -l words
    for arg in $argv
        switch "x$arg"
            case x--update
                _hpt_update
                return
            case x--cd x--no-cd
                set -a flags $arg
            case '*'
                set -a words $arg
        end
    end

    # plain cd stays here, so it behaves exactly like this shell's cd
    switch "x$words[1]"
        case x- x--
            cd $words
            return
        case xcd
            cd $words[2..-1]
            return
    end
    if test (count $words) -eq 0
        cd $HOME
        return
    end
    if test (count $words) -eq 1; and _hpt_is_path $words[1]
        set -l dest $words[1]
        switch "x$dest"
            case 'x~'
                set dest $HOME
            case 'x~/*'
                set dest $HOME/(string sub -s 3 -- $dest)
        end
        if not test -d "$dest"
            echo "hpt: no such folder: $words[1]" >&2
            return 1
        end
        cd $dest
        return
    end

    # everything else is hpt-helper's job; it names a folder in $tmp when this shell should go there
    set -l tmp (command mktemp); or return 1
    set -l tty 0
    isatty stdin; and set tty 1
    _hpt_helper run --cd-file $tmp --tty $tty --shell (status fish-path) $flags $words
    set -l rc $status
    set -l dir (command cat $tmp)
    command rm -f $tmp
    if test -n "$dir"
        cd $dir; or return 1
    end
    return $rc
end

# --- Tab completion --------------------------------------------------------

function _hpt_known_commands
    printf '%s\n' cd ignore resume
    _hpt_helper commands 2>/dev/null | command cut -f1
end

function _hpt_complete
    set -l typed (commandline -opc) # the words before the one being completed
    set -l current (commandline -ct)
    if _hpt_is_path $current; or test "$typed[2]" = cd
        __fish_complete_directories $current
        return
    end
    test (count $typed) -eq 1; and _hpt_known_commands
    _hpt_helper complete "$current" 2>/dev/null | command cut -f1 | command sort -fu
end

complete -c hpt -f -a '(_hpt_complete)'
