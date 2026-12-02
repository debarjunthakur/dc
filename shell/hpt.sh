# hpt (bash and zsh). Source this file from your profile.
#   hpt NAME            go to the folder called NAME
#   hpt COMMAND TARGET  run COMMAND (code, claude, opencode, ...: hpt-helper commands) in TARGET
#   hpt --update        update hpt to the latest release
#   hpt ignore NAME     never index folders called NAME
#   hpt PATH            same as cd PATH (hpt .., hpt -, hpt ~/x; "hpt cd PATH" also works)
# It is a shell function because only the shell itself can change its own directory.

_hpt_helper() { command "${HPT_HELPER:-hpt-helper}" "$@"; }

_hpt_settings_dir() {
  if [ -n "${HPT_CONFIG_DIR-}" ]; then printf '%s' "$HPT_CONFIG_DIR"
  else printf '%s/hpt' "${XDG_CONFIG_HOME:-$HOME/.config}"; fi
}

# Path-like targets are literal paths: no index lookup.
_hpt_is_path() {
  case $1 in
    .|..|'~'|'~/'*|/*|\\*|*/*|*\\*) return 0 ;;
  esac
  return 1
}

# Commands come from hpt-helper: the built-in list (_.json) plus your commands file.
# Prints the program and arguments for the command NAME.
_hpt_command_line() {
  local name run about
  while IFS=$'\t' read -r name run about; do
    if [ "$name" = "$1" ]; then printf '%s' "$run"; return 0; fi
  done < <(_hpt_helper commands 2>/dev/null)
  return 1
}

_hpt_known_commands() {
  printf 'cd ignore'
  local name rest
  while IFS=$'\t' read -r name rest; do
    printf ' %s' "$name"
  done < <(_hpt_helper commands 2>/dev/null)
}

# hpt --update: run the installer's update mode on the folder hpt-helper is in.
_hpt_update() {
  local helper tmp rc url=https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.sh
  helper=$(command -v "${HPT_HELPER:-hpt-helper}") || { echo "hpt: cannot find hpt-helper" >&2; return 1; }
  tmp=$(mktemp) || return 1
  # download completely before running, so a broken connection never runs half a script
  if command -v curl >/dev/null 2>&1; then command curl -fsSL -o "$tmp" "$url"
  else command wget -q -O "$tmp" "$url"; fi &&
    HPT_INSTALL_DIR=$(command dirname "$helper") command sh "$tmp" --update
  rc=$?
  command rm -f "$tmp"
  [ "$rc" -eq 0 ] || echo "hpt: update failed" >&2
  return $rc
}

# Print the folder for TARGET, or return 1 with a message.
_hpt_resolve() {
  local t=$1 matches count choice
  if _hpt_is_path "$t"; then
    case $t in
      '~') t=$HOME ;;
      '~/'*) t=$HOME/${t#'~/'} ;;
    esac
    if [ -d "$t" ]; then printf '%s\n' "$t"; return 0; fi
    echo "hpt: no such folder: $1" >&2
    return 1
  fi
  matches=$(_hpt_helper query "$t" 2>/dev/null)
  if [ -z "$matches" ]; then
    echo "hpt: no folder named '$t' (new folders appear on their own while the watcher runs; otherwise run: hpt-helper scan)" >&2
    return 1
  fi
  count=$(printf '%s\n' "$matches" | wc -l | tr -d ' ')
  if [ "$count" -eq 1 ]; then printf '%s\n' "$matches"; return 0; fi
  _hpt_pick "$matches" "$count"
}

# Several matches: fzf if installed, else a numbered list. Enter or Ctrl-C cancels (returns 1).
_hpt_pick() {
  local matches=$1 count=$2 choice i line
  if [ ! -t 0 ]; then
    echo "hpt: several folders match; run interactively to choose:" >&2
    printf '  %s\n' "$matches" >&2
    return 1
  fi
  if command -v fzf >/dev/null 2>&1; then
    choice=$(printf '%s\n' "$matches" | fzf --height=40% --reverse --prompt='hpt> ') || return 1
    [ -n "$choice" ] || return 1
    printf '%s\n' "$choice"
    return 0
  fi
  i=0
  while IFS= read -r line; do
    i=$((i + 1))
    printf '%3d) %s\n' "$i" "$line" >&2
  done <<EOF
$matches
EOF
  printf 'Pick 1-%s (Enter cancels): ' "$count" >&2
  IFS= read -r choice || return 1
  case $choice in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$choice" -ge 1 ] && [ "$choice" -le "$count" ] || return 1
  printf '%s\n' "$matches" | sed -n "${choice}p"
}

_hpt_usage() {
  cat >&2 <<'EOF'
usage: hpt                      go to the home folder
       hpt NAME                 go to the folder called NAME (picker when several match)
       hpt COMMAND TARGET       run COMMAND in TARGET (code, claude, opencode, ...; list: hpt-helper commands)
       hpt ignore NAME...       never index folders called NAME (hpt ignore AppData)
       hpt PATH                 same as cd PATH (hpt .., hpt ../.., hpt ~, hpt -, hpt /abs/path)
       hpt cd PATH              the same, spelled out
       hpt --update             update hpt to the latest release
flags: --cd     always change this shell to the folder after COMMAND, no question
       --no-cd  never change this shell's folder after COMMAND, no question
TARGET is a name from the index, or a path (., .., ../.., ~, anything with a slash).
EOF
}

hpt() {
  [ -n "${ZSH_VERSION-}" ] && setopt localoptions shwordsplit
  local mode="" i=$# dir cmd cmdline rc answer
  while [ "$i" -gt 0 ]; do # pull the flags out, keep the other arguments in order
    case $1 in
      --cd) mode=cd ;;
      --no-cd) mode=nocd ;;
      -h|--help) _hpt_usage; return 0 ;;
      --update) _hpt_update; return ;;
      *) set -- "$@" "$1" ;;
    esac
    shift
    i=$((i - 1))
  done

  case ${1-} in -|-L|-P|-e|-@|--) builtin cd "$@"; return ;; esac # cd's own "previous folder" and options

  case $# in
    0) builtin cd -- "$HOME"; return ;;
    1)
      if [ "$1" = cd ]; then builtin cd; return; fi
      dir=$(_hpt_resolve "$1") || return 1
      builtin cd -- "$dir"; return ;;
  esac

  if [ "$1" = cd ]; then shift; builtin cd "$@"; return; fi
  if [ "$1" = ignore ]; then shift; _hpt_helper ignore "$@"; return; fi
  cmd=$1
  if ! cmdline=$(_hpt_command_line "$cmd"); then
    echo "hpt: unknown command '$cmd'. Known commands: $(_hpt_known_commands)" >&2
    echo "    Add more to $(_hpt_settings_dir)/commands, or use: hpt NAME" >&2
    return 1
  fi
  if [ $# -gt 2 ]; then echo "hpt: too many arguments" >&2; _hpt_usage; return 1; fi
  dir=$(_hpt_resolve "$2") || return 1

  ( builtin cd -- "$dir" && set -f && command $cmdline )
  rc=$?

  case $mode in
    cd) builtin cd -- "$dir" ;;
    nocd) ;;
    *)
      # no point asking about the folder we are already in
      if [ -t 0 ] && [ "$(builtin cd -- "$dir" && pwd -P)" != "$(pwd -P)" ]; then
        printf 'Do you want that location opened in this shell session as well? [y/N] ' >&2
        IFS= read -r answer
        case $answer in y|Y|yes|YES|Yes) builtin cd -- "$dir" ;; esac
      fi ;;
  esac
  return $rc
}

# --- Tab completion --------------------------------------------------------

_hpt_names() { _hpt_helper complete "$1" 2>/dev/null | cut -f1 | sort -fu; }

if [ -n "${BASH_VERSION-}" ] && type complete >/dev/null 2>&1; then
  _hpt_complete_bash() {
    local cur=${COMP_WORDS[COMP_CWORD]} first=${COMP_WORDS[1]} line
    COMPREPLY=()
    if [ "$COMP_CWORD" -gt 2 ]; then return; fi
    if _hpt_is_path "$cur" || { [ "$COMP_CWORD" -eq 2 ] && [ "$first" = cd ]; }; then
      while IFS= read -r line; do COMPREPLY+=("$line"); done < <(compgen -d -- "$cur")
      return
    fi
    if [ "$COMP_CWORD" -eq 1 ]; then
      while IFS= read -r line; do COMPREPLY+=("$line"); done < <(compgen -W "$(_hpt_known_commands)" -- "$cur")
    fi
    while IFS= read -r line; do COMPREPLY+=("$(printf '%q' "$line")"); done < <(_hpt_names "$cur")
  }
  complete -o nospace -F _hpt_complete_bash hpt
fi

if [ -n "${ZSH_VERSION-}" ]; then
  _hpt_complete_zsh() {
    local -a names
    if (( CURRENT > 3 )); then return; fi
    if [[ $words[CURRENT] == */* || $words[CURRENT] == .* || $words[CURRENT] == '~'* ]] || { (( CURRENT == 3 )) && [[ $words[2] == cd ]]; }; then
      _files -/
      return
    fi
    if (( CURRENT == 2 )); then compadd -- ${=$(_hpt_known_commands)}; fi
    names=("${(@f)$(_hpt_names "$PREFIX")}")
    compadd -- $names
  }
  _hpt_register_compdef() {
    (( $+functions[compdef] )) || return
    compdef _hpt_complete_zsh hpt
    precmd_functions=(${precmd_functions:#_hpt_register_compdef})
  }
  if (( $+functions[compdef] )); then compdef _hpt_complete_zsh hpt
  else precmd_functions+=(_hpt_register_compdef); fi
fi
