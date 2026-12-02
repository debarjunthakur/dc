#!/bin/sh
# hpt installer for macOS and Linux.
#   curl -fsSL https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.sh | sh
#   ... | sh -s -- --manual      show and confirm each step, create no background service
#   ... | sh -s -- --uninstall   remove everything hpt installed
#   ... | sh -s -- --update      replace an installed hpt with the latest release (what hpt --update runs)
# Options: --auto, --manual, --no-service (auto, but no background watcher), --update, --uninstall, --yes (skip questions, for scripts), --help
# Environment: HPT_BASE_URL (where releases live), HPT_VERSION, HPT_INSTALL_DIR, HPT_ROOTS (colon separated)
# Needs no admin rights. Questions are read from the terminal, so piping into sh works.
set -eu

REPO=${HPT_REPO:-debarjunthakur/hpt}
if [ -n "${HPT_BASE_URL:-}" ]; then BASE=$HPT_BASE_URL
elif [ -n "${HPT_VERSION:-}" ]; then BASE=https://github.com/$REPO/releases/download/$HPT_VERSION
else BASE=https://github.com/$REPO/releases/latest/download; fi
BIN_DIR=${HPT_INSTALL_DIR:-$HOME/.local/bin}
MARK_BEGIN='# >>> hpt >>>'
MARK_END='# <<< hpt <<<'

MODE=""      # auto | manual | uninstall
ASSUME_YES=0
NO_SERVICE=0

say()  { printf '%s\n' "$*"; }
fail() { printf 'hpt installer: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
hpt installer for macOS and Linux
  curl -fsSL https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.sh | sh
  ... | sh -s -- --manual      show and confirm each step, create no background service
  ... | sh -s -- --uninstall   remove everything hpt installed
  ... | sh -s -- --update      replace an installed hpt with the latest release (what hpt --update runs)
Options: --auto, --manual, --no-service (auto, but no background watcher), --update, --uninstall, --yes (skip questions, for scripts), --help
Environment: HPT_BASE_URL, HPT_VERSION, HPT_INSTALL_DIR, HPT_ROOTS (colon separated)
EOF
}

for arg in "$@"; do
  case $arg in
    --auto) MODE=auto ;;
    --manual) MODE=manual ;;
    --uninstall) MODE=uninstall ;;
    --update) MODE=update ;;
    --yes|-y) ASSUME_YES=1 ;;
    --no-service) NO_SERVICE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown option $arg (try --help)" ;;
  esac
done

# --- questions: always from the terminal, never from the piped script ---------

have_tty() { (: </dev/tty) 2>/dev/null; }

# ask PROMPT: succeeds on y/yes. With --yes it answers yes; with no terminal it refuses.
ask() {
  [ "$ASSUME_YES" -eq 1 ] && return 0
  have_tty || fail "no terminal to ask on; re-run with --yes to proceed without questions"
  printf '%s' "$1" >/dev/tty
  read -r answer </dev/tty || return 1
  case $answer in y|Y|yes|YES|Yes) return 0 ;; *) return 1 ;; esac
}

# ask_yes PROMPT: like ask, but Enter means yes. End of input is not Enter.
ask_yes() {
  [ "$ASSUME_YES" -eq 1 ] && return 0
  have_tty || fail "no terminal to ask on; re-run with --yes to proceed without questions"
  printf '%s' "$1" >/dev/tty
  read -r answer </dev/tty || return 1
  case $answer in ''|y|Y|yes|YES|Yes) return 0 ;; *) return 1 ;; esac
}

choose_mode() {
  [ -n "$MODE" ] && return
  if [ "$ASSUME_YES" -eq 1 ]; then MODE=auto; return; fi
  have_tty || fail "no terminal to ask on; re-run with --auto --yes (or --manual --yes)"
  printf 'Install hpt automatically, or step by step?\n  [a] Auto    - install, set up the shell, and start the background watcher\n  [m] Manual  - show each command and run it only when you say so; no background service\nChoose [a/m]: ' >/dev/tty
  read -r answer </dev/tty || fail "no answer"
  case $answer in a|A|auto|Auto) MODE=auto ;; m|M|manual|Manual) MODE=manual ;; *) fail "nothing changed: please answer a or m" ;; esac
}

# --- platform -----------------------------------------------------------------

detect_platform() {
  case $(uname -s) in
    Linux) OS=linux ;;
    Darwin) OS=darwin ;;
    *) fail "unsupported system $(uname -s); on Windows use install.ps1" ;;
  esac
  case $(uname -m) in
    x86_64|amd64) ARCH=amd64 ;;
    aarch64|arm64) ARCH=arm64 ;;
    *) fail "unsupported CPU $(uname -m) (need amd64 or arm64)" ;;
  esac
  ASSET=hpt-helper_${OS}_${ARCH}
  if [ "$OS" = darwin ]; then DATA_DIR=$HOME/Library/Application\ Support/hpt; else DATA_DIR=${XDG_CONFIG_HOME:-$HOME/.config}/hpt; fi
  FISH_CONF=${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d/hpt.fish
  PS_PROFILE=${XDG_CONFIG_HOME:-$HOME/.config}/powershell/profile.ps1
}

fetch() { # fetch URL DEST
  if command -v curl >/dev/null 2>&1; then curl -fsSL -o "$2" "$1"
  elif command -v wget >/dev/null 2>&1; then wget -q -O "$2" "$1"
  else fail "need curl or wget"; fi
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
  else fail "need sha256sum or shasum to verify the download"; fi
}

# listed_sum ASSET CHECKSUMS: the checksum listed for ASSET.
listed_sum() { awk -v n="$1" '$2 == n || $2 == "*" n { print $1 }' "$2" | head -n 1; }

# verify_sum FILE ASSET CHECKSUMS: abort unless FILE matches the checksum listed for ASSET.
verify_sum() {
  want=$(listed_sum "$2" "$3")
  [ -n "$want" ] || fail "no checksum listed for $2 in checksums.txt"
  got=$(sha256_of "$1")
  if [ "$want" != "$got" ]; then
    rm -f "$1"
    fail "checksum mismatch for $2 (expected $want, got $got); nothing was installed"
  fi
  say "  checksum ok: $got"
}

# --- profile editing: one marked block, replaced rather than duplicated --------

remove_block() { # remove_block FILE [BEGIN END]
  [ -f "$1" ] || return 0
  awk -v b="${2:-$MARK_BEGIN}" -v e="${3:-$MARK_END}" '$0 == b { skip = 1 } !skip { print } $0 == e { skip = 0 }' "$1" > "$1.hpt-tmp"
  cat "$1.hpt-tmp" > "$1" # cat keeps the file's permissions and symlinks
  rm -f "$1.hpt-tmp"
}

add_block() { # add_block FILE
  remove_block "$1"
  {
    printf '%s\n' "$MARK_BEGIN"
    printf 'case ":$PATH:" in *":%s:"*) ;; *) PATH="%s:$PATH" ;; esac\n' "$BIN_DIR" "$BIN_DIR"
    printf '[ -f "%s/hpt.sh" ] && . "%s/hpt.sh"\n' "$DATA_DIR" "$DATA_DIR"
    printf '%s\n' "$MARK_END"
  } >> "$1"
}

# fish and PowerShell: fish reads every file in conf.d, so ours is a file of its own.
has_fish() { command -v fish >/dev/null 2>&1; }
has_pwsh() { command -v pwsh >/dev/null 2>&1; }

shells_found() {
  found=""
  command -v bash >/dev/null 2>&1 && found="$found bash"
  { command -v zsh >/dev/null 2>&1 || [ "$OS" = darwin ]; } && found="$found zsh"
  has_fish && found="$found fish"
  has_pwsh && found="$found PowerShell"
  printf '%s' "${found# }"
}

write_fish_conf() {
  mkdir -p "$(dirname "$FISH_CONF")" || return 1
  q_bin=$(printf '%s' "$BIN_DIR" | sed "s/['\\\\]/\\\\&/g")
  q_data=$(printf '%s' "$DATA_DIR" | sed "s/['\\\\]/\\\\&/g")
  {
    printf '# written by the hpt installer; its --uninstall removes this file\n'
    printf "contains -- '%s' \$PATH; or set -gx PATH '%s' \$PATH\n" "$q_bin" "$q_bin"
    printf "test -f '%s/hpt.fish'; and source '%s/hpt.fish'\n" "$q_data" "$q_data"
  } > "$FISH_CONF"
}

add_ps_block() {
  mkdir -p "$(dirname "$PS_PROFILE")" || return 1
  remove_block "$PS_PROFILE"
  q_bin=$(printf '%s' "$BIN_DIR" | sed "s/'/''/g")
  q_data=$(printf '%s' "$DATA_DIR" | sed "s/'/''/g")
  {
    printf '%s\n' "$MARK_BEGIN"
    printf "if (':' + \$env:PATH + ':' -notlike '*:%s:*') { \$env:PATH = '%s:' + \$env:PATH }\n" "$q_bin" "$q_bin"
    printf "if (Test-Path -LiteralPath '%s/hpt.ps1') { . '%s/hpt.ps1' }\n" "$q_data" "$q_data"
    printf '%s\n' "$MARK_END"
  } >> "$PS_PROFILE"
}

profile_files() {
  command -v bash >/dev/null 2>&1 && printf '%s\n' "$HOME/.bashrc"
  { command -v zsh >/dev/null 2>&1 || [ "$OS" = darwin ]; } && printf '%s\n' "$HOME/.zshrc"
  # macOS Terminal starts bash as a login shell, which reads .bash_profile rather than .bashrc
  { [ "$OS" = darwin ] && [ -f "$HOME/.bash_profile" ]; } && printf '%s\n' "$HOME/.bash_profile"
  return 0
}

# --- the old name: hpt used to be called dc -----------------------------------

OLD_BEGIN='# >>> dc (directory commander) >>>'
OLD_END='# <<< dc <<<'

old_paths() {
  OLD_SETTINGS=${DC_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/dc}
  if [ "$OS" = darwin ]; then OLD_DATA=$HOME/Library/Application\ Support/dc; else OLD_DATA=${XDG_CONFIG_HOME:-$HOME/.config}/dc; fi
}

old_binaries() {
  for f in "$HOME/.local/bin/dc-helper" "$BIN_DIR/dc-helper"; do [ -f "$f" ] && printf '%s
' "$f"; done | sort -u
}

old_service_files() {
  for f in "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/dc-watcher.service" "$HOME/Library/LaunchAgents/io.github.debarjunthakur.dc-watcher.plist"; do
    [ -f "$f" ] && printf '%s
' "$f"
  done
  return 0
}

old_profiles() {
  for f in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.bash_profile" "$HOME/.profile"; do
    [ -f "$f" ] && grep -qF "$OLD_BEGIN" "$f" && printf '%s
' "$f"
  done
  return 0
}

old_settings_files() {
  for n in roots exclude commands; do [ -f "$OLD_SETTINGS/$n" ] && printf '%s
' "$OLD_SETTINGS/$n"; done
  return 0
}

old_list() {
  old_binaries
  old_service_files
  old_profiles | sed 's/$/ (the dc lines in it)/'
  old_settings_files | sed 's/$/ (copied to hpt, and kept)/'
}

copy_old_settings() {
  mkdir -p "$SETTINGS_DIR" || return 1
  old_settings_files | while IFS= read -r f; do
    to=$SETTINGS_DIR/${f##*/}
    [ -e "$to" ] || cp "$f" "$to"
  done
}

remove_old() {
  old_binaries | while IFS= read -r f; do # the old program removes its own service and cache
    [ -x "$f" ] && { "$f" --uninstall --yes </dev/null || say "  (old dc could not remove everything)"; }
  done
  if [ -n "$(old_service_files)" ]; then
    if [ "$OS" = darwin ]; then launchctl bootout "gui/$(id -u)/io.github.debarjunthakur.dc-watcher" 2>/dev/null || true
    else systemctl --user disable --now dc-watcher.service 2>/dev/null || true; fi
    old_service_files | while IFS= read -r f; do rm -f "$f"; done
  fi
  old_profiles | while IFS= read -r f; do remove_block "$f" "$OLD_BEGIN" "$OLD_END"; done
  old_binaries | while IFS= read -r f; do rm -f "$f"; done
  rm -f "$OLD_DATA/dc.sh" "$OLD_DATA/dc.ps1" "$OLD_DATA/index.dc" "$OLD_DATA/watcher.log" "$OLD_DATA/dc.sock"
  rmdir "$OLD_DATA" 2>/dev/null || true
}

# --- install ------------------------------------------------------------------

# step DESCRIPTION COMMAND: print it (plan), or run it (auto), or confirm then run it (manual).
step() {
  case $PHASE in
    plan) printf '  - %s\n      $ %s\n' "$1" "$2" ;;
    run)
      if [ "$MODE" = manual ]; then
        printf '\n%s\n  $ %s\n' "$1" "$2"
        ask "  Run this step? [y/N] " || { say "  skipped"; return 0; }
      else
        say "$1"
      fi
      eval "$2" || fail "step failed: $1"
      ;;
  esac
}

steps() {
  step "Create $BIN_DIR for the hpt-helper program" "mkdir -p \"$BIN_DIR\""
  step "Download hpt-helper for $OS/$ARCH from $BASE" "fetch \"$BASE/$ASSET\" \"$TMP/$ASSET\" && fetch \"$BASE/checksums.txt\" \"$TMP/checksums.txt\""
  step "Verify the download's SHA-256 checksum (aborts on mismatch)" "verify_sum \"$TMP/$ASSET\" \"$ASSET\" \"$TMP/checksums.txt\""
  step "Install hpt-helper into $BIN_DIR" "install -m 755 \"$TMP/$ASSET\" \"$BIN_DIR/hpt-helper\""
  step "Write the hpt shell function to $DATA_DIR/hpt.sh" "mkdir -p \"$DATA_DIR\" && \"$BIN_DIR/hpt-helper\" init bash > \"$DATA_DIR/hpt.sh\""
  for f in $(profile_files); do
    step "Add the hpt block (PATH + shell function) to $f, once" "add_block \"$f\""
  done
  if has_fish; then
    step "Write the hpt fish function to $DATA_DIR/hpt.fish" "mkdir -p \"$DATA_DIR\" && \"$BIN_DIR/hpt-helper\" init fish > \"$DATA_DIR/hpt.fish\""
    step "Load it in fish with a file of its own, $FISH_CONF" "write_fish_conf"
  fi
  if has_pwsh; then
    step "Write the hpt PowerShell function to $DATA_DIR/hpt.ps1" "mkdir -p \"$DATA_DIR\" && \"$BIN_DIR/hpt-helper\" init powershell > \"$DATA_DIR/hpt.ps1\""
    step "Add the hpt block to the PowerShell profile $PS_PROFILE, once" "add_ps_block"
  fi
  if [ -n "${HPT_ROOTS:-}" ]; then
    step "Save the folders to index (HPT_ROOTS) to $SETTINGS_DIR/roots" "mkdir -p \"$SETTINGS_DIR\" && printf '%s\\n' \"\$HPT_ROOTS\" | tr ':' '\\n' > \"$SETTINGS_DIR/roots\""
  fi
  [ "$MIGRATE" -eq 1 ] && step "Copy your dc roots/exclude/commands files to $SETTINGS_DIR (nothing is overwritten)" "copy_old_settings"
  step "Build the first folder index" "\"$BIN_DIR/hpt-helper\" scan"
  if [ "$MODE" = auto ] && [ "$NO_SERVICE" -eq 0 ]; then
    step "Start the background watcher so new folders appear on their own" "\"$BIN_DIR/hpt-helper\" service install || say '  (could not create the service; run hpt-helper scan to refresh the index by hand)'"
  fi
  [ "$MIGRATE" -eq 1 ] && step "Remove the old dc install (service, profile lines, program)" "remove_old"
  return 0
}

roots_text() {
  if [ -n "${HPT_ROOTS:-}" ]; then printf '%s' "$HPT_ROOTS"; else printf '%s (your home folder; change it in %s/roots)' "$HOME" "${SETTINGS_DIR:-~/.config/hpt}"; fi
}

service_text() {
  if [ "$OS" = darwin ]; then printf 'launchd LaunchAgent io.github.debarjunthakur.hpt-watcher in ~/Library/LaunchAgents'
  else printf 'systemd user service hpt-watcher.service (systemctl --user enable --now)'; fi
}

do_install() {
  detect_platform
  SETTINGS_DIR=${HPT_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/hpt}
  choose_mode
  old_paths
  MIGRATE=0
  OLD=$(old_list)
  say ""
  if [ -n "$OLD" ]; then
    say "Found an old dc install (hpt is its new name):"
    printf '%s
' "$OLD" | sed 's/^/  - /'
    say ""
    [ "$MODE" = manual ] && MIGRATE=1 # manual mode asks before each step anyway
  fi
  if [ "$MODE" = auto ]; then
    say "hpt will do the following (no admin rights needed):"
    say "  Shells found: $(shells_found)"
    say "  Folders indexed: $(roots_text)"
    say "  Background watcher: $(service_text)"
    say "  Undo everything later: re-run this installer with --uninstall"
    TMP=/tmp/hpt-install; PHASE=plan; steps
    say ""
    ask_yes "Go ahead? [Y/n] " || { say "Nothing was changed."; exit 0; }
    if [ -n "$OLD" ] && ask "Remove it (service, profile lines, program) and copy its settings to hpt? [y/N] "; then MIGRATE=1; fi
  else
    say "Manual mode: each step below is shown first and runs only if you say yes."
    say "No background service is created, so new folders will not appear until you run: hpt-helper scan"
  fi
  TMP=$(mktemp -d)
  PHASE=run; steps
  rm -rf "$TMP"
  say ""
  say "Done. Open a new terminal (or run: . \"$DATA_DIR/hpt.sh\") and try: hpt --help"
  if [ "$MODE" = manual ]; then
    say "Reminder: new folders appear only after you run: hpt-helper scan   (or start the watcher: hpt-helper service install)"
  fi
  case ":$PATH:" in *":$BIN_DIR:"*) ;; *) say "Note: $BIN_DIR is added to PATH by your profile; new shells will have it." ;; esac
}

# --- update: the program and the shell function only; profiles and settings stay ----

do_update() {
  detect_platform
  helper=$BIN_DIR/hpt-helper
  if [ ! -x "$helper" ]; then
    [ -n "$(old_paths; old_binaries)" ] && fail "dc has been renamed to hpt: run the installer without --update to move over"
    fail "no hpt-helper in $BIN_DIR; run the installer without --update"
  fi
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  fetch "$BASE/checksums.txt" "$TMP/checksums.txt" || fail "could not download checksums.txt from $BASE"
  if [ "$(sha256_of "$helper")" = "$(listed_sum "$ASSET" "$TMP/checksums.txt")" ]; then
    say "hpt is already up to date ($("$helper" --version))"
    return 0
  fi
  say "Downloading $ASSET from $BASE"
  fetch "$BASE/$ASSET" "$TMP/$ASSET" || fail "could not download $ASSET"
  verify_sum "$TMP/$ASSET" "$ASSET" "$TMP/checksums.txt"
  install -m 755 "$TMP/$ASSET" "$helper" || fail "could not replace $helper"
  mkdir -p "$DATA_DIR" && "$helper" init bash > "$DATA_DIR/hpt.sh" || fail "could not write $DATA_DIR/hpt.sh"
  if [ -f "$DATA_DIR/hpt.fish" ]; then "$helper" init fish > "$DATA_DIR/hpt.fish" || fail "could not write $DATA_DIR/hpt.fish"; fi
  if [ -f "$DATA_DIR/hpt.ps1" ]; then "$helper" init powershell > "$DATA_DIR/hpt.ps1" || fail "could not write $DATA_DIR/hpt.ps1"; fi
  if "$helper" service status | grep -q 'installed: true'; then
    "$helper" service install || say "  (could not restart the watcher; run: hpt-helper service restart)"
  fi
  say "Updated to $("$helper" --version). Open a new terminal to load the new hpt function."
}

# --- uninstall ----------------------------------------------------------------

do_uninstall() {
  detect_platform
  say "This will remove:"
  say "  - the background watcher (service) and the index cache, via hpt-helper --uninstall"
  for f in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.bash_profile" "$HOME/.profile"; do
    [ -f "$f" ] && grep -qF "$MARK_BEGIN" "$f" && say "  - the hpt lines in $f"
  done
  [ -f "$PS_PROFILE" ] && grep -qF "$MARK_BEGIN" "$PS_PROFILE" && say "  - the hpt lines in $PS_PROFILE"
  [ -e "$FISH_CONF" ] && say "  - $FISH_CONF"
  [ -e "$BIN_DIR/hpt-helper" ] && say "  - $BIN_DIR/hpt-helper"
  say "  - the shell functions in $DATA_DIR"
  say "Your roots/exclude/commands/defaults files stay where they are."
  ask "Remove all of this? [y/N] " || { say "Nothing was changed."; exit 0; }
  if [ -x "$BIN_DIR/hpt-helper" ]; then "$BIN_DIR/hpt-helper" --uninstall --yes || say "  (hpt-helper could not remove everything; see above)"; fi
  for f in "$HOME/.bashrc" "$HOME/.zshrc" "$HOME/.bash_profile" "$HOME/.profile"; do remove_block "$f"; done
  remove_block "$PS_PROFILE"
  rm -f "$BIN_DIR/hpt-helper" "$DATA_DIR/hpt.sh" "$DATA_DIR/hpt.fish" "$DATA_DIR/hpt.ps1" "$FISH_CONF"
  rmdir "$DATA_DIR" 2>/dev/null || true
  say "hpt is removed. Open a new terminal to drop the hpt function from running shells."
}

case $MODE in
  uninstall) do_uninstall ;;
  update) do_update ;;
  *) do_install ;;
esac
