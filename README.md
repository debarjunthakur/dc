# dc - directory commander

Jump to any project folder by name, or run an editor on it, from any shell on Windows, macOS and Linux.

```text
dc api                 # go to the folder called "api" (picker if several)
dc code api            # open it in VS Code, then ask whether this shell should go there too
dc nano .              # run nano in the current folder
dc ignore AppData      # never index folders called AppData again
dc ..                  # same as cd .. (also dc ../.., dc ~, dc -, dc /any/path)
```

Folders only: dc never indexes or matches files. A small background watcher keeps the index current, so a folder you create now is findable about a quarter of a second later. There are no delays, animations or countdowns, and no telemetry: the only network access is the installer's download.

## Install

macOS and Linux:

```sh
curl -fsSL https://raw.githubusercontent.com/debarjunthakur/dc/main/install/install.sh | sh
```

Windows (PowerShell 5.1 or 7):

```powershell
irm https://raw.githubusercontent.com/debarjunthakur/dc/main/install/install.ps1 | iex
```

Open a new terminal afterwards. The installer needs **no admin rights**. It first asks whether you want **auto** or **manual**:

| | Auto | Manual |
|---|---|---|
| What it does | Lists everything it will do (folders to index, the service or task and its name, how to undo it), asks `Go ahead? [y/N]`, then installs, adds the shell function, builds the index and starts the watcher. | Shows each command and what it does and runs it only if you answer `y`. |
| Background watcher | Yes: systemd user service / launchd LaunchAgent / Task Scheduler task | **No.** New folders are not found until you run `dc-helper scan` again (or later run `dc-helper service install`). |

Pass the choice up front: `... | sh -s -- --manual` and `... | sh -s -- --auto`; on Windows `& ([scriptblock]::Create((irm <url>))) -Manual`. Other flags: `--yes`/`-Yes` (no questions, for scripts), `--no-service`/`-NoService` (auto without the watcher), `--uninstall`/`-Uninstall`. Questions are read from the terminal, so piping into `sh` works; with no terminal and no `--yes` the installer changes nothing.

What it changes:

- Downloads `dc-helper` for your OS and CPU (amd64 or arm64) from the latest GitHub Release and **verifies its SHA-256** against the release's `checksums.txt`; a mismatch aborts.
- Installs to `~/.local/bin` (Windows: `%LOCALAPPDATA%\dc`, which also holds `dc-watcher.exe`) and puts it on your PATH.
- Adds one marked block to your shell profiles (`~/.bashrc`, `~/.zshrc`; both PowerShell `profile.ps1` files). Re-running never duplicates it. On Windows it sets the current-user execution policy to `RemoteSigned` only if the policy would otherwise block your profile.
- Pin a version with `DC_VERSION=v1.0.0`; choose the folders to index with `DC_ROOTS=/path/a:/path/b` (Windows: semicolons).

### Unsigned binaries (SmartScreen and Gatekeeper)

The binaries are not code-signed. Installing with the commands above downloads them with `curl`/PowerShell, which does not attach the "downloaded from the internet" mark, so neither warning normally appears. If you download a binary in a **browser** instead:

- **Windows SmartScreen** ("Windows protected your PC"): click **More info**, then **Run anyway**. Or run `Unblock-File dc-helper.exe`.
- **macOS Gatekeeper** ("cannot be opened because the developer cannot be verified"): right-click the file, choose **Open**, then **Open**; or run `xattr -d com.apple.quarantine dc-helper`.

Check a download yourself with `sha256sum -c checksums.txt` (macOS: `shasum -a 256 -c checksums.txt`) or `Get-FileHash`.

## Use

| Command | What happens |
|---|---|
| `dc` | go to your home folder |
| `dc NAME` | go to the folder called `NAME`. One match: immediate. Several: a numbered picker (`fzf` if installed). Enter or Ctrl-C cancels and changes nothing. |
| `dc COMMAND TARGET` | run `COMMAND` in `TARGET` as a child process; your shell stays where it is (see below) |
| `dc ignore NAME...` | never index folders called `NAME` again (see [Ignoring folders](#ignoring-folders)) |
| `dc PATH` | exactly like `cd PATH`: `dc ..`, `dc ../..`, `dc ~`, `dc -` (previous folder), `dc /abs/path`. In bash and zsh also `dc -P PATH` and `dc -L PATH`. (The older spelling `dc cd PATH` still works.) |
| `dc --help` | usage |

**Targets.** A *path-like* target is a literal path relative to the current folder and never touches the index: `.`, `..`, `../..`, `~`, anything starting with `/` or `\`, anything containing a slash (Windows also `C:`). Any other word is looked up by name. Matching is by folder name, case-insensitive, best tier first: exact, then prefix, then substring, then fuzzy subsequence (`zbra` finds `zebra-crossing`).

**Commands.** Built in: `code` (runs `code .`), `nano` and `vi` (started inside the folder). A command word with no target is a folder name (`dc code` goes to a folder called `code`). An unknown first word followed by a target is an error that lists the known commands. Add any executable on your PATH in the `commands` file (see Configuration).

### The editor question

`dc code api` runs `code .` inside `api` as a child process, so your shell's folder does not change. When the command finishes, and only if the shell is interactive, you are asked:

```text
Do you want that location opened in this shell session as well? [y/N]
```

`y` changes the shell to that folder; Enter or `n` leaves it. It is never asked in scripts or when stdin is not a terminal. Skip the question with:

- `--cd` - always change the shell's folder afterwards: `dc --cd code api`
- `--no-cd` - never change it: `dc code api --no-cd`

### Ignoring folders

```sh
dc ignore AppData                 # several at once: dc ignore build "My Backups"
```

Every folder with that name, anywhere under your roots, and everything inside it, leaves the index at once and is never indexed again. The whole folder name must match, ignoring case (`dc ignore AppData` keeps `appdata-notes`). It takes names, not paths. The names are added to the `exclude` file (see Configuration), and a running watcher is restarted to pick them up. To undo, delete the line from that file, then run `dc-helper service restart` and `dc-helper scan`.

`dc ignore` with nothing after it means "go to the folder called ignore"; `dc-helper ignore` prints where the list is.

### Tab completion and suggestions

- **bash, zsh:** Tab completes folder names and command names; after `cd` or for path-like words it completes directories.
- **PowerShell 5.1 and 7:** Tab completion via `Register-ArgumentCompleter`. On PowerShell 7.2+ with PSReadLine you also get inline predictions of folder names; this is set up right after the first prompt appears so it never slows startup, and is skipped on older versions.

## Configuration

Settings live in `~/.config/dc/` (Windows: `%USERPROFILE%\.dc\`). All files are plain text, one entry per line, `#` starts a comment.

| File / variable | Meaning | Default |
|---|---|---|
| `DC_ROOTS` | folders to index, colon-separated (Windows: semicolon); overrides `roots` | - |
| `roots` | folders to index, one per line | your home folder |
| `exclude` | extra folder names never indexed or entered (`dc ignore` adds to it) | built in: `node_modules .git .cache .npm .Trash dist target` |
| `commands` | extra commands for `dc COMMAND TARGET`: `name` runs `name .`; `name=args` runs `name args` (may be empty) | - |

Example `commands`: `idea` / `subl=.` / `nano=-l`. After changing `roots`, run `dc-helper service restart`.

The index cache, watcher log and socket live in `%LOCALAPPDATA%\dc`, `~/Library/Application Support/dc` or `$XDG_CONFIG_HOME/dc` (`~/.config/dc`). `DC_DATA_DIR` and `DC_CONFIG_DIR` relocate them.

### dc-helper

```text
dc-helper scan                       rebuild the index now
dc-helper query [--limit N] [--all] NAME
dc-helper complete [--limit N] PREFIX    "name<TAB>path" lines
dc-helper ignore NAME...             never index folders with these names
dc-helper watch                      run the watcher in the foreground
dc-helper status                     roots, cache, watcher state
dc-helper service install|remove|restart|stop|status
dc-helper --uninstall [--yes]
dc-helper --version | --help
```

## How the watcher works

`dc-helper watch` keeps the index in memory and answers the shell over a Unix socket (macOS/Linux) or a named pipe (Windows); without it, `dc-helper` reads the cache file directly (about 0.2-0.3 s for a million folders).

- Folder create, rename and delete events are grouped for 200 ms; a new folder's whole subtree is rescanned, because its contents may already exist.
- At start it serves the cache at once, then rescans in the background to catch changes made while it was off. After the computer sleeps it runs a catch-up scan.
- **Linux** uses inotify, one watch per folder. If `fs.inotify.max_user_watches` is too low, the watcher says so in `watcher.log` and `dc-helper status`, and falls back to a rescan every 2 minutes. To raise the limit yourself: `echo 'fs.inotify.max_user_watches=524288' | sudo tee /etc/sysctl.d/60-dc.conf && sudo sysctl --system`. dc never does this itself.
- **macOS** uses kqueue (one file descriptor per folder); past the descriptor limit it falls back to the same periodic rescan. **Windows** uses one recursive `ReadDirectoryChangesW` per root: no per-folder limit.
- It runs as a per-user service, no admin needed: a **systemd user service** `dc-watcher.service`, a **launchd LaunchAgent** `io.github.debarjunthakur.dc-watcher`, or a **Task Scheduler task** `dc-watcher` that runs at logon through the window-less `dc-watcher.exe`. Log: `watcher.log` in the data folder.

Measured on this repo's test machines (1,000,000 folders): scan 22-26 s cold (6-12 s warm), cache load 0.2-0.3 s, exact/prefix lookup under 1 ms in memory (about 5 ms through the CLI and the watcher), substring 10-17 ms, fuzzy 30-43 ms, and a new folder searchable after about 240 ms.

## Uninstall

```sh
curl -fsSL https://raw.githubusercontent.com/debarjunthakur/dc/main/install/install.sh | sh -s -- --uninstall
```

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/debarjunthakur/dc/main/install/install.ps1))) -Uninstall
```

It lists what it will remove and asks first. It removes the service or task, the profile lines, the binaries and the cache. Your `roots`, `exclude` and `commands` files are kept. (`dc-helper --uninstall` alone removes the service and cache.)

## Manual build and test

```sh
go build -o dc-helper ./cmd/dc-helper
go test ./...                              # unit + watcher integration tests
bash test/shell/test_dc.sh bash            # also: zsh test/shell/test_dc.sh zsh
bash test/linux/installer_test.sh          # installer in a clean HOME against a fake release
pwsh -File test/windows/installer_test.ps1 # Windows installer (also with powershell.exe)
Invoke-Pester test/shell/dc.Tests.ps1      # PowerShell function (Pester 5+)
docker build -f test/linux/Dockerfile -t dc-test . && docker run --rm dc-test
go run ./test/bench -n 1000000             # scan and lookup timings
```

Releases: push a tag like `v1.0.0`; `.github/workflows/release.yml` tests, cross-compiles for windows, darwin and linux on amd64 and arm64, and attaches the binaries and `checksums.txt`. Design choices and their reasons: [docs/DECISIONS.md](docs/DECISIONS.md).
