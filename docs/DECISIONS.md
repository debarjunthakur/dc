# Decisions

Every choice I made without asking, with the reason. Measurements come from this repo's own tests (see the PR description for the commands).

## Repository and process

1. **The remote was empty.** `debarjunthakur/dc` had no commits and no default branch, so there was nothing to inspect and a pull request needs a base branch to exist. I created `main` with a single empty commit (no code) so the draft PR into the default branch is possible, and pushed everything else only to `dc-v1`. *Reason:* GitHub makes the first pushed branch the default, which would have made `dc-v1` the default and the PR impossible.
2. **Dependencies: three, all small.** `fsnotify` (inotify and kqueue), `go-winio` (Windows named pipes), `golang.org/x/sys` (Windows `ReadDirectoryChangesW`). Everything else is the standard library. *Reason:* no Go standard-library API watches folders or opens named pipes.
3. **CGO is off for release builds.** All six targets cross-compile from one Linux runner with no toolchains. This is why macOS uses kqueue (decision 17) and not FSEvents.

## Index and lookup (`internal/index`)

4. **One sorted slice, no filters, no radix tree.** Entries are `(lowercased leaf name, path)` sorted by name then path. Exact, prefix and `complete` lookups are binary searches. *Measured at 1,000,000 folders (best of 20):* complete/exact/prefix are under 1 ms in memory (Linux: 0.3 µs to 2 µs; Windows: below timer resolution). A radix tree would not help because binary search is already instant.
5. **No trigram index (yet).** The brief allows one "when the index is large". Measured at 1M folders: substring scan 10-17 ms, fuzzy subsequence scan 30-43 ms, both under the 50 ms target on a Windows desktop and a Linux container. A subsequence match such as `prj` for `project` shares no trigrams with the query, so a trigram index could only speed up the substring tier, not the fuzzy one, and it would cost a second structure to build and keep updated. I will add one if a real index crosses roughly 3M folders. `Query --all` (all four tiers at once) takes 75-250 ms at 1M; the shell never uses it.
6. **`query` returns only the best non-empty tier** (exact, else prefix, else substring, else fuzzy). *Reason:* `hpt api` should go straight to a folder named `api` and not open a picker because `api-gateway` also exists. `--all` returns every tier in rank order.
7. **Tie-breaks inside a tier:** exact-case match first, fuzzy: tightest window first, then shallower path, then shorter name, then alphabetical.
8. **Path-suffix queries.** `hpt-helper query a/b` requires the parent folders to match the end of the path (case-insensitive) and then ranks by the last segment. The shell function treats any target containing a slash as a literal path, as the brief says, so this is only reachable by calling `hpt-helper` directly.
9. **Cache file** is plain text: header (`hpt-index 1`, `updated`, `root` lines, `---`), then one path per line in sorted order, written to a temp file and renamed. Loading 1M entries takes 190-300 ms and does not sort (a sortedness check re-sorts a hand-edited file). Folder names containing a newline are skipped because the format is line-based.
10. **Scanning** is a work queue with `NumCPU*2` workers, unsorted `ReadDir`, excluded names skipped before descending. Symlinks and Windows junctions are never followed (loops, duplicates). 1M folders: 22 s cold and 6-12 s warm (Linux container on overlayfs), 26 s (Windows 11, NTFS, Defender on).
11. **Exclusions** are matched case-insensitively against a folder's own name; the roots themselves are never excluded. Defaults are exactly the list in the brief. Users add names, one per line, in an `exclude` file next to the `roots` file.
12. **Where files live.** `DataDir` (cache, socket, log, `hpt.sh`/`hpt.ps1`) follows the brief: `%LOCALAPPDATA%\hpt`, `~/Library/Application Support/hpt`, `$XDG_CONFIG_HOME/hpt` or `~/.config/hpt`. `SettingsDir` (`roots`, `exclude`, `commands`) is `~/.config/hpt` on macOS and Linux, `%USERPROFILE%\.hpt` on Windows. `HPT_DATA_DIR` and `HPT_CONFIG_DIR` override both; the tests use them to stay isolated.
13. **Limits:** `query` prints at most 50 folders, `complete` at most 200 (`--limit` changes it).
14. **If the cache is missing or was built from other roots,** any `query` scans and saves it first. A fresh manual install therefore works before anyone runs `hpt-helper scan`.

**`hpt ignore NAME...`** appends names to the same `exclude` file, so there is one list and one matching rule (whole folder name, any depth). Paths are refused rather than half-supported. The cache is pruned in place instead of rescanned, so it is instant; a running watcher is stopped first (it would save its old index back) and restarted through the service. A lone `hpt ignore` stays a folder name, like `hpt code`. A custom command named `ignore` is shadowed.

## Watcher (`internal/watch`, `internal/ipc`)

15. **One idempotent rule for every event:** for a changed path, if it is a folder, rescan its subtree and replace that subtree in the index; if it no longer exists and is in the index, drop it and everything below it; if it is a file, ignore it. Rename is just a delete plus a create. Paths nested under another path in the same batch are dropped (`prune`), so copying a 50,000-folder tree is one rescan. A new folder is watched before it is scanned, so nothing created in between is missed.
16. **Debounce:** the first event opens a 200 ms window and the batch is flushed when it closes. A constant stream cannot postpone the flush. *Measured:* a new folder is searchable 200-235 ms after creation on Windows (native watcher, also through the real scheduled task) and on Linux.
17. **Per-platform backends behind one interface.** Linux: inotify via fsnotify, one watch per folder. macOS: kqueue via fsnotify, one file descriptor per folder. *Known limit:* a large home folder exceeds the default macOS descriptor limit, so the watcher falls back to periodic rescans (decision 19). FSEvents would avoid this but needs CGO (decision 3). Windows: one recursive `ReadDirectoryChangesW` per root, filtered to folder-name changes, so there is no per-folder limit and no file-event noise.
18. **Start-up:** serve the cached index immediately, then rescan once in the background and watch whatever it finds. On inotify/kqueue the watches are added shallowest folder first (adding 1,000,000 watches takes tens of seconds, so the top of every root must be covered before the deep folders), and after a rescan only folders that were not in the previous index get a new watch. *Measured at 1M folders on Linux:* a folder created in the root right after the watcher answers is searchable 240 ms later, while the remaining watches are still being added; one earlier run, before this ordering existed, took 23 s because the root was not yet watched and the folder only appeared with the start-up rescan. A changed `roots` setting forces a rescan. The index is saved at most every 2 s when dirty, and on exit.
19. **Watch limit:** when the OS refuses a watch, the watcher marks itself `degraded`, logs the exact `sysctl` line to raise `fs.inotify.max_user_watches`, and rescans every 2 minutes. It never raises the limit (needs root). `hpt-helper status` shows the state.
20. **Sleep/wake:** a 5 s ticker compares wall-clock time (monotonic reading stripped, since it stops during sleep); a gap over 20 s means the machine slept and triggers a catch-up scan. An OS event-overflow also triggers a full rescan.
21. **IPC** is a one-line request (`verb<TAB>argument`) and plain reply lines. Unix: socket in the data dir, mode 0600. Windows: a named pipe whose name is a hash of the data dir (one pipe per user and per test sandbox), restricted to the owning user and SYSTEM. If no watcher answers within 300 ms, the client reads the cache file itself.
22. **Long macOS socket paths** (the limit is 104 bytes) are not handled specially; `~/Library/Application Support/hpt/hpt.sock` is about 60 bytes for ordinary user names.

## Windows binaries

23. **Two executables from one source.** `hpt-helper.exe` is a normal console program, because a GUI-subsystem program cannot print to the console and PowerShell does not wait for it, which would break `hpt-helper query`. `hpt-watcher.exe` is the same code built with `-H=windowsgui`, and only the logon task runs it, so no window flashes. `hpt-helper service install` picks the sibling `hpt-watcher.exe`. The watcher logs to `watcher.log` (trimmed at 1 MiB on start) because it has no console.

## Services (`internal/service`)

24. **Names:** systemd `hpt-watcher.service` in `~/.config/systemd/user`; launchd label `io.github.debarjunthakur.hpt-watcher` (RunAtLoad, KeepAlive); Task Scheduler `hpt-watcher`.
25. **Windows task** is registered from XML (`schtasks /Create /XML`) with a logon trigger for the current user, `LeastPrivilege`, no battery restrictions, no time limit, restart 3 times on failure. It needs no admin: verified as a non-elevated user.
26. **Re-installing** stops a running watcher first (`hpt-helper service stop`) so Windows can replace the files; on Linux `service install` restarts the unit so a replaced binary is picked up.
27. **No systemd session** (containers, some SSH sessions): `service install` fails with a clear message and the installer carries on; the index still updates via `hpt-helper scan`.

## Shell integration (`shell/`)

28. **`builtin cd`, not `command cd`.** The brief says `command cd`. In zsh, `command` skips builtins and fails with "command not found: cd" (found by the zsh test run). `builtin cd` is correct in both shells and also bypasses user functions and aliases.
29. **Built-in commands and their arguments:** `code` runs `code .`; `nano` and `vi` run with no arguments, because `nano .` fails ("is a directory") and `vi .` only browses the folder in vim with netrw. Both start with the folder as their working directory. Extra commands go in the `commands` file: `name` runs `name .`, `name=args` runs `name args` (empty args allowed). A line in the file overrides a built-in of the same name.

    **Since 0.2.0 the built-ins live in `_.json`** (embedded by `commands.go`), so adding a tool needs no code. `hpt-helper commands` merges it with the user's file, replacing the two separate parsers in the shell scripts. `run` is split on spaces and never passed to a shell; a test restricts what an entry may contain, and review is the real control. `claude` and `opencode` run in the current terminal, like `vi`; hpt does not open new terminal windows.
30. **`hpt PATH` is `cd PATH`.** A single path-like word (`..`, `../..`, `~`, `/abs`, `a/b`, `C:\x`) is a literal path, and `hpt -` goes to the previous folder, so `hpt ..` needs no `cd`. In bash and zsh a leading `-L`, `-P`, `-e`, `-@` or `--` is handed to the shell's own `cd`. Only a bare word with no slash is looked up in the index, so a subfolder of the current folder is reached with `hpt ./name` or `hpt name/sub`; `hpt name` means "the folder called name anywhere". PowerShell has no `-P`/`-L`, so `hpt -` is the only extra there.

    **`hpt cd PATH`** passes its arguments straight to the shell's `cd` (so `-`, `~` and `..` behave like `cd`) and never consults the index. `hpt cd` alone goes home. `hpt code` alone is the folder named `code`; `hpt cd` alone is `cd` (the keyword wins).
31. **Path-like** means exactly: `.`, `..`, `~`, anything starting with `~/`, `/` or `\`, anything containing `/` or `\`, and on Windows a leading `C:`. Everything else is looked up in the index and never treated as a relative folder.
32. **Flags** `--cd` and `--no-cd` may appear anywhere in the arguments. Without a flag the question appears only when stdin is a terminal (`[ -t 0 ]`; `[Console]::IsInputRedirected` in PowerShell). The prompt goes to stderr and the answer is read from stdin; only `y`/`yes` navigates. The question is skipped when the target is the folder the shell is already in (`hpt nano .`), since there is nothing to change.
33. **Picker** (replaced in 0.3.0, decision 55)**:** `fzf` if installed (stdin must be a terminal), else a numbered list. Enter, anything that is not a valid number, or Ctrl-C cancels with no change. Without a terminal it prints the matches and fails instead of guessing.
34. **Commands run in a subshell** (`( builtin cd -- "$dir" && command "$cmd" ... )`; Push-Location/Pop-Location in `finally` for PowerShell), so a failing editor or `set -f` cannot leak into the user's shell. The exit status is returned.
35. **Tab completion** offers folder names (unique, case-insensitive) plus command names in the first position, and ordinary directory completion after `cd` or for path-like words. zsh registers with `compdef`, or waits for `compinit` with a one-shot `precmd` hook if it has not run yet.
36. **Inline suggestions:** skipped for bash and zsh (optional in the brief; zsh-autosuggestions already suggests earlier `hpt` lines). PowerShell 7.2+ with PSReadLine gets a real predictor. It needs a compiled class, which costs a moment, so it is compiled once on the first idle after startup and never delays the prompt. It queries the watcher's named pipe directly (about 1 ms) and only changes `PredictionSource` from `History` to `HistoryAndPlugin`; any other setting is left alone. Older versions skip it. Verified: compile, registration (`Get-PSSubsystem` shows it registered) and suggestions through the pipe. Not verified: the idle-event timing in a real interactive PSReadLine session, because the test harness has no interactive console.
37. **The scripts are embedded** in `hpt-helper` (`hpt-helper init bash|zsh|powershell`), so the function always matches the binary's version and the installer downloads only the binary. Profiles load a file in the data dir rather than running `hpt-helper init` at every start, which would add a process launch to each new shell.

## Installers

38. **One marked block per profile** (`# >>> hpt >>>` … `# <<< hpt <<<`) holds both the PATH line and the `source` line. Installing replaces the block, so re-runs never duplicate lines; uninstalling removes it. Files edited: `~/.bashrc` if bash exists, `~/.zshrc` if zsh exists or on macOS, `~/.bash_profile` on macOS only if it already exists. Windows: both `Documents\WindowsPowerShell\profile.ps1` and `Documents\PowerShell\profile.ps1`.
39. **Modes.** Interactive and no flag: ask "auto or manual" first. Auto: print the roots, the service name and how to undo it, then every step with its exact command, then ask "Go ahead?". Manual: show each command and what it does and run it only on `y`; no service is created; the closing message says new folders will not appear until `hpt-helper scan`. All questions are read from `/dev/tty` (`CONIN$`/`Read-Host` on Windows), so `curl … | sh` works. With no terminal and no `--yes` the installer refuses and changes nothing; `--yes` is for scripts. Extra flag `--no-service`/`-NoService` runs auto mode without the background watcher.
40. **Integrity:** the binary is downloaded with `checksums.txt` from the same release and the SHA-256 is compared before anything is installed; a mismatch deletes the download and aborts. `HPT_VERSION` pins a release; `HPT_BASE_URL` points at another location (used by the tests with a `file://` release).
41. **Windows extras:** the installer adds the install folder to the *user* PATH (registry, no admin) and, only if the effective execution policy is `Restricted` or `Undefined`, sets the current-user policy to `RemoteSigned` so the profile can load. It warns and changes nothing under `AllSigned`. Uninstall does not revert the execution policy (it may have been set for other reasons). Test hooks: `HPT_PROFILES`, `HPT_SKIP_PATH`.
42. **Uninstall is split.** `hpt-helper --uninstall [--yes]` removes the service/task, stops the watcher, and deletes the cache, log, socket and shell file. The installer's `--uninstall` additionally removes the profile blocks, the PATH entry and the binaries, and calls the helper first. Both list what they will remove and ask first. `roots`, `exclude` and `commands` are never deleted (they are the user's own files).
43. **Install location:** `~/.local/bin` (Unix) and `%LOCALAPPDATA%\hpt` (Windows), overridable with `HPT_INSTALL_DIR`.
44. **Release assets:** `hpt-helper_<os>_<arch>[.exe]`, `hpt-watcher_windows_<arch>.exe` and `checksums.txt` (`sha256sum` format), built with `-trimpath -s -w` and the tag as version. The installer fetches `releases/latest/download/…`.

**`hpt --update`** downloads the installer from `main` to a temp file and runs its update mode, rather than updating from inside `hpt-helper`: Windows cannot replace a running program, and the installers already verify checksums. Update replaces only the programs and the shell function and restarts the watcher if one is installed; it does not touch profiles, PATH or settings, and asks nothing because the command is the consent. "Up to date" means the installed binary's checksum equals the latest release's.

## Privacy and safety

45. **No telemetry.** The only network access in the whole project is the download made by the installer or `hpt --update`. The index holds folder paths only; no file is opened or listed (directory reads return entry names and types).
46. **Nothing destructive on its own.** Uninstall confirms first; the tests run only in temp directories and a throwaway container, except the real Task Scheduler test, which creates and then deletes one task and sets two user environment variables for the duration of the test.

## Known gaps (also listed in the PR)

47. Not run anywhere: macOS (launchd, kqueue, bash 3.2, Gatekeeper behaviour), a real systemd user session, a real interactive PSReadLine session, ARM64 Windows/Linux. The code compiles for all six targets in CI.
48. The binaries are unsigned (README: SmartScreen and Gatekeeper).

## Rename to hpt (0.3.0)

49. **`dc` became `hpt`, with no alias.** `dc` is also the Unix desk calculator, so a shim would keep shadowing it. Programs, variables (`HPT_*`), folders, service names, pipe and socket, cache file and profile markers all changed together.
50. **Moving over is the installer's job.** A fresh install that finds `dc` (program, service, profile block or settings) lists it and asks separately, default no. It copies `roots`, `exclude` and `commands` without overwriting, installs hpt first, and only then removes the old service (through the old program's own `--uninstall`), profile block and binaries. Old settings files are kept. `--update` cannot cross the rename, so it says to run the installer.

## One brain, thin shells (0.3.0)

51. **`hpt-helper run --cd-file FILE <arguments>` does everything.** The shell functions only keep what must be the shell's own: changing folder (`hpt`, `hpt ..`, `hpt -`, `hpt PATH`, `hpt cd ...`, `-L`/`-P`), `--update` (Windows cannot replace a running program) and Tab completion. The helper writes a folder to FILE only when the shell should go there, and its exit status is the function's.
52. **Two extra options before the user's arguments.** `--tty 0|1`: the shell says whether it is interactive, because under mintty the helper's input is a pipe even at a prompt. `--error-file`: PowerShell only, so hpt's errors stay PowerShell errors (`$?`, `-ErrorAction Stop`).
53. **Tools are found the way your shell finds them.** In Git Bash the helper asks `sh` first and lets it `cd` and run the tool, so extension-less scripts (`vi`, personal wrappers) keep winning over a Windows program of the same name. In PowerShell a `.ps1` on PATH is the fallback. PowerShell functions and aliases are no longer usable as commands: a command must be a program or script on PATH, as the README says.
54. **A tool that cannot be started** exits 127 and does not ask about changing folder.

## fish and the other installer shells (0.3.0)

72. **fish gets a file of its own in `conf.d`**, so installing and uninstalling never edit `config.fish`.
73. **The installers set up every shell they find:** bash, zsh, fish and PowerShell on macOS and Linux (`~/.config/powershell/profile.ps1`); Windows PowerShell, PowerShell 7 and Git Bash on Windows. Git Bash files are written without a byte-order mark and with Unix line endings. fish and zsh inside MSYS2 are not detected: set them up with `hpt-helper init`.
74. **In PowerShell on macOS or Linux** `hpt --update` runs the `sh` installer, and the inline predictor is Windows only (it speaks to the watcher over a named pipe).
75. **bash 3.2 and `set -e`:** the wrapper calls the helper without `command`, which in that version ends the shell on failure even before `||`.

## Installer prompt and honesty (0.3.0)

76. **Auto install asks `Go ahead? [Y/n]`**: choosing "auto" already said yes, so Enter goes on. End of input is not Enter, and with no terminal nothing changes. Manual steps, uninstall and removing an old `dc` stay `[y/N]`, because they delete or the user asked to confirm each.
77. **The README says what was run and what was not.** Terminals hpt could not be tried in have their commands covered by tests only, and a failing way always falls through to one that works.

## Several folders (0.3.0)

66. **A tab runs `hpt-helper tab FILE`.** The folder, arguments, `PATH`, shell and hint travel in a one-time file in the data folder (`jobs/`, mode 0600, deleted when read, swept after a day). Launchers therefore never see a path they could read as syntax: Windows Terminal splits on `;` even inside quotes ([terminal#13264](https://github.com/microsoft/terminal/issues/13264)). Only `PATH` (and Git Bash's `MSYSTEM`) is carried over, so no other environment variable, which may hold a secret, is written to disk.
67. **The current terminal is detected by what it sets** (`TMUX`, `ZELLIJ`, `STY`, `TERM_PROGRAM`, `WEZTERM_PANE`, `KITTY_WINDOW_ID`, `WT_SESSION`, `GNOME_TERMINAL_SCREEN`, `KONSOLE_VERSION`; XFCE Terminal sets nothing, so its process is looked for). `TERM_PROGRAM` is believed first, because the others are inherited by terminals started from them. Over SSH only the multiplexers apply.
68. **Terminal.app gets windows, not tabs:** a tab means sending keystrokes, which needs the Accessibility permission and can type into the wrong window.
69. **A strategy that fails hands the remaining folders to the next,** so no folder opens twice. Terminals that stay running are given 300 ms to refuse.
70. **`"gui": true` in `_.json`** marks programs that open their own window (`code`); they run once per folder. Commands you add yourself are treated as terminal programs.
71. **Recording happens after every folder and choice is settled** and before anything starts, so a cancelled command records nothing.

## Resume (0.3.0)

63. **`resume` in `_.json` is the whole command**, checked against `claude --help` (2.1.334) and `opencode --help` (2.2.7), and for the tools not installed here against the official docs: [Codex](https://developers.openai.com/codex/cli/features) (`codex resume --last`) and [Antigravity](https://antigravity.google/docs/cli/commands/resume) (`agy --continue`). A command is an agent only if it has one.
64. **`recent` in the data folder** holds one line per folder (`tool<TAB>time<TAB>path`, 200 at most), written before the agent starts. Folders are compared as the file system does, so another spelling of the same folder still matches. Uninstall removes it.
65. **A failed resume is not retried or turned into a new session**; the exit status is passed on with a line saying how to start fresh. Status 130 (Ctrl-C) says nothing.

## Remembered folders (0.3.0)

61. **`defaults` in the settings folder**, one line per command and name (`command<TAB>name<TAB>path`, path last). Names are compared without case. It is asked only after a real choice among several folders at a prompt; a script uses a saved folder but never saves or drops one. A user who uninstalls keeps it.
62. **State files are written under a lock file, then renamed into place,** so two shells neither lose each other's lines nor read half a file. A lock older than 2 s was left by a crash and is removed.

## Picker (0.3.0)

55. **The picker is built in and `fzf` is no longer used**, so mouse, number keys and wording are the same on every machine.
56. **`golang.org/x/term` was added** for raw mode and the terminal size on all three systems; the standard library has neither.
57. **Windows reads console input records** (`ReadConsoleInputW`), not escape sequences: it works for keys, clicks and wheel in the old console, Windows Terminal and over SSH. Elsewhere raw bytes are parsed (SGR and the older X10 mouse reports).
58. **It draws on the terminal device** (`/dev/tty`, `CONOUT$`) in the alternate screen with wrapping off, so captured stdout stays clean and mouse rows are screen rows. A click counts on release, so no stray release reaches the next program. Input is read only while the list is open, so nothing steals the tool's first key. The size is polled every 200 ms because not every platform signals a resize.
59. **Number keys move the highlight; Enter chooses.** `1` then `2` is row 12 when there is one. Enter with nothing typed now takes the highlighted row (in the numbered prompt it still cancels).
60. **Numbered prompt as the fallback** when input is not a terminal (mintty without a pseudo console), `TERM=dumb`, or raw mode is refused.
