# hpt (bash and zsh). Source this file from your profile.
#   hpt NAME            go to the folder called NAME
#   hpt COMMAND TARGET  run COMMAND (code, claude, opencode, ...: hpt-helper commands) in TARGET
#   hpt resume [NAME]   go on with the last agent session there
#   hpt --update        update hpt to the latest release
#   hpt ignore NAME     never index folders called NAME
#   hpt PATH            same as cd PATH (hpt .., hpt -, hpt ~/x; "hpt cd PATH" also works)
# It is a shell function because only the shell itself can change its own directory.

# not "command hpt-helper": under set -e, bash 3.2 exits on any failing "command ...", even before ||
_hpt_helper() { "${HPT_HELPER:-hpt-helper}" "$@"; }

# Path-like targets are literal paths: the shell's own cd handles them.
_hpt_is_path() {
  case $1 in
    .|..|'~'|'~/'*|/*|\*|*/*|*\*) return 0 ;;
  esac
  return 1
}

_hpt_known_commands() {
  printf 'cd ignore resume'
  local name rest
  while IFS=$'\t' read -r name rest; do
    printf ' %s' "$name"
  done < <(_hpt_helper commands 2>/dev/null)
}

# hpt --update: run the installer's update mode on the folder hpt-helper is in.
_hpt_update() {
  local helper tmp rc url=https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.sh
  helper=$(command -v "${HPT_HELPER:-hpt-helper}") || { echo "hpt: cannot find hpt-helper" >&2; return 1; }
  case $(command uname -s) in
    MINGW*|MSYS*|CYGWIN*) # on Windows the PowerShell installer owns the programs
      HPT_INSTALL_DIR=$(command cygpath -w "$(command dirname "$helper")") \
        powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm ${url%sh}ps1))) -Update"
      return ;;
  esac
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

hpt() {
  [ -n "${ZSH_VERSION-}" ] && setopt localoptions shwordsplit
  local flags="" i=$# tmp dir tty=0 rc dest shell=${BASH-}
  [ -n "${ZSH_VERSION-}" ] && shell=$(command -v zsh)
  while [ "$i" -gt 0 ]; do # pull --cd/--no-cd out, keep the other arguments in order
    case $1 in
      --update) _hpt_update; return ;;
      --cd|--no-cd) flags="$flags $1" ;;
      *) set -- "$@" "$1" ;;
    esac
    shift
    i=$((i - 1))
  done

  # plain cd stays here, so it behaves exactly like this shell's cd
  case ${1-} in
    -|-L|-P|-e|-@|--) builtin cd "$@"; return ;;
    cd) shift; builtin cd "$@"; return ;;
  esac
  if [ $# -eq 0 ]; then builtin cd -- "$HOME"; return; fi
  if [ $# -eq 1 ] && _hpt_is_path "$1"; then
    case $1 in
      '~') dest=$HOME ;;
      '~/'*) dest=$HOME/${1#'~/'} ;;
      *) dest=$1 ;;
    esac
    if [ ! -d "$dest" ]; then echo "hpt: no such folder: $1" >&2; return 1; fi
    builtin cd -- "$dest"; return
  fi

  # everything else is hpt-helper's job; it names a folder in $tmp when this shell should go there
  tmp=$(command mktemp) || return 1
  [ -t 0 ] && tty=1
  rc=0
  _hpt_helper run --cd-file "$tmp" --tty "$tty" --shell "$shell" $flags "$@" || rc=$?
  dir=""
  IFS= read -r dir <"$tmp" || true # an empty file: stay put (and survive set -e)
  command rm -f "$tmp"
  if [ -n "$dir" ]; then builtin cd -- "$dir" || return 1; fi
  return $rc
}

# --- Tab completion --------------------------------------------------------

_hpt_names() { _hpt_helper complete "$1" 2>/dev/null | cut -f1 | sort -fu; }

if [ -n "${BASH_VERSION-}" ] && type complete >/dev/null 2>&1; then
  _hpt_complete_bash() {
    local cur=${COMP_WORDS[COMP_CWORD]} first=${COMP_WORDS[1]} line
    COMPREPLY=()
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
