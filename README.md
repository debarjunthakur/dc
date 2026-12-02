# dc - directory commander

Jump to any project folder by name, or open an editor or AI coding agent in it, from any shell on Windows, macOS and Linux.

```text
dc api                 # go to the folder called "api" (picker if several)
dc code api            # open it in VS Code, then ask whether this shell should go there too
dc claude api          # start Claude Code in it
dc opencode api        # start opencode in it
dc codex api           # start Codex CLI in it
dc agy api             # start Antigravity CLI in it
dc nano .              # run nano in the current folder
dc ignore AppData      # never index folders called AppData again
dc --update            # update dc to the latest release
dc ..                  # same as cd .. (also dc ../.., dc ~, dc -, dc /any/path)
```

Want your own tool in there (`dc aider api`, `dc cursor api`, ...)? One line in [`_.json`](_.json) makes it work; [Contributing](#contributing) lists everything a pull request needs.

Folders only: dc never indexes or matches files. A small background watcher keeps the index current, so a folder you create now is findable about a quarter of a second later. There are no delays, animations or countdowns, and no telemetry: the only network access is downloading dc when you install it or run `dc --update`.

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

## Update

```sh
dc --update
```

It downloads the latest [GitHub Release](https://github.com/debarjunthakur/dc/releases), verifies its SHA-256, replaces `dc-helper` and the shell function, and restarts the watcher if you have one. Your profiles, settings and index stay as they are. If you already have the latest release it says so and changes nothing. Open a new terminal afterwards. It runs the installer's update mode, fetched from this repository's `main` branch.

`dc --update` arrived in 0.2.0. To update from 0.1.0, run this once:

```sh
curl -fsSL https://raw.githubusercontent.com/debarjunthakur/dc/main/install/install.sh | sh -s -- --update
```

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/debarjunthakur/dc/main/install/install.ps1))) -Update
```

If you installed with `DC_INSTALL_DIR`, set it for that one command too (`dc --update` finds the folder by itself).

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
| `dc COMMAND TARGET` | run `COMMAND` in `TARGET` as a child process; your shell stays where it is (see [Commands](#commands)) |
| `dc ignore NAME...` | never index folders called `NAME` again (see [Ignoring folders](#ignoring-folders)) |
| `dc PATH` | exactly like `cd PATH`: `dc ..`, `dc ../..`, `dc ~`, `dc -` (previous folder), `dc /abs/path`. In bash and zsh also `dc -P PATH` and `dc -L PATH`. (The older spelling `dc cd PATH` still works.) |
| `dc --update` | update to the latest release (see [Update](#update)) |
| `dc --help` | usage |

**Targets.** A *path-like* target is a literal path relative to the current folder and never touches the index: `.`, `..`, `../..`, `~`, anything starting with `/` or `\`, anything containing a slash (Windows also `C:`). Any other word is looked up by name. Matching is by folder name, case-insensitive, best tier first: exact, then prefix, then substring, then fuzzy subsequence (`zbra` finds `zebra-crossing`).

### Commands

`dc COMMAND TARGET` starts a tool inside a folder. `TARGET` is a name or a path: `dc claude api`, `dc opencode .`, `dc nano ../notes`.

| Command | Runs inside the folder | Tool |
|---|---|---|
| `code` | `code .` | Visual Studio Code |
| `nano` | `nano` | nano |
| `vi` | `vi` | vi or Vim |
| `claude` | `claude` | [Claude Code](https://claude.com/claude-code) |
| `opencode` | `opencode` | [opencode](https://opencode.ai) |
| `codex` | `codex` | [OpenAI Codex CLI](https://github.com/openai/codex) |
| `agy` | `agy` | [Antigravity CLI](https://antigravity.google) |

dc does not install these tools: the program must already be on your PATH. Terminal tools such as `claude`, `opencode`, `codex` and `agy` take over the current terminal; when you quit them you are back in your shell.

- The list comes from [`_.json`](_.json). `dc-helper commands` prints what your install has, including your own.
- For commands only you need, use the `commands` file (see [Configuration](#configuration)). For tools others use too, [add them to `_.json`](#contributing).
- A command word with no target is a folder name: `dc claude` goes to a folder called `claude`. `cd` and `ignore` are reserved.
- An unknown first word followed by a target is an error that lists the known commands.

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
| `commands` | your own commands for `dc COMMAND TARGET`: `name` runs `name .`; `name=args` runs `name args` (may be empty). A line here wins over a built-in of the same name | built-ins from `_.json` |

Example `commands`, one per line: `idea` (runs `idea .`), `claude=--continue` (`dc claude api` now runs `claude --continue`), `nano=-l`. After changing `roots`, run `dc-helper service restart`.

The index cache, watcher log and socket live in `%LOCALAPPDATA%\dc`, `~/Library/Application Support/dc` or `$XDG_CONFIG_HOME/dc` (`~/.config/dc`). `DC_DATA_DIR` and `DC_CONFIG_DIR` relocate them.

### dc-helper

```text
dc-helper scan                       rebuild the index now
dc-helper query [--limit N] [--all] NAME
dc-helper complete [--limit N] PREFIX    "name<TAB>path" lines
dc-helper ignore NAME...             never index folders with these names
dc-helper commands                   "name<TAB>run<TAB>about" for every command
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

## Contributing

Contributions are welcome. The easiest and most useful one is teaching dc about a tool you use.

### Add a command to `_.json`

[`_.json`](_.json) at the top of the repository is the list of every built-in `dc COMMAND TARGET`. It is compiled into `dc-helper`, and the bash, zsh and PowerShell functions, Tab completion and error messages all read it from there. One line in this file is enough to make a new tool work, with no Go or shell code. A pull request also adds a row to the [Commands](#commands) table, and some names need a test updated (step 5).

Each entry has three fields, all required:

| Field | Meaning | Rules |
|---|---|---|
| `name` | the word typed after `dc` | lowercase letters, digits and `-`; unique; not `cd` or `ignore` |
| `run` | what runs, with the target folder as its working directory | the program's name as found on PATH, then any arguments, separated by single spaces |
| `about` | what it does | one short line |

How to write `run`:

| The tool | `run` | `dc NAME api` does, inside `api` |
|---|---|---|
| is a terminal app that works on the current folder | `"aider"` | `aider` |
| needs to be told which folder to open | `"code ."` | `code .` |
| needs flags | `"mytool --here ."` | `mytool --here .` |
| has a program name that differs from the word you want to type | `name` `"cursor"`, `run` `"cursor-agent"` | `cursor-agent` |

There are no quotes, variables, pipes, `&&` or paths: `run` is split on spaces and the program is started directly. The same entry must work on Windows, macOS and Linux.

#### Walkthrough: adding `aider`

1. Fork the repository on GitHub, then clone your fork and make a branch:

   ```sh
   git clone https://github.com/YOUR-NAME/dc
   cd dc
   git checkout -b add-aider
   ```

2. Add one line to `_.json`, **after the last entry** (the shell tests expect the existing order). Mind the comma after the entry above it; JSON allows none after the last one.

   ```json
     { "name": "agy",      "run": "agy",      "about": "Antigravity CLI, an AI coding agent, started inside the folder" },
     { "name": "aider",    "run": "aider",    "about": "Aider, an AI coding agent, started inside the folder" }
   ]
   ```

3. Check the file. You need [Go](https://go.dev/dl/) (the version in `go.mod` or newer):

   ```sh
   go test ./internal/config
   ```

   It names the entry and the rule if something is wrong.

4. Try it for real, with the tool installed. This uses your build in the current terminal only and leaves your installed dc alone:

   ```sh
   # bash or zsh
   go build -o dc-helper ./cmd/dc-helper
   export DC_HELPER=$PWD/dc-helper
   . shell/dc.sh
   "$DC_HELPER" commands   # aider is listed
   dc aider .              # aider starts here
   ```

   ```powershell
   # PowerShell
   go build -o dc-helper.exe ./cmd/dc-helper
   $env:DC_HELPER = "$PWD\dc-helper.exe"
   . .\shell\dc.ps1
   & $env:DC_HELPER commands
   dc aider .
   ```

   `dc aider .` fails with an error if the tool itself is not installed.

5. Run all the tests, as CI does:

   ```sh
   go vet ./...
   go test ./...
   bash test/shell/test_dc.sh bash
   zsh test/shell/test_dc.sh zsh      # if you have zsh
   ```

   ```powershell
   Invoke-Pester test/shell/dc.Tests.ps1   # needs Pester 5.5 or newer
   ```

   `aider` needs no test changes to pass the Go and bash tests. Some other additions do, because `test/shell/test_dc.sh` expects exact Tab completion results:

   | Your change | Failing check | What to do |
   |---|---|---|
   | a name starting with `co` | `bash Tab completion offers commands and folders` | add the name to the expected list |
   | a name starting with `al` | `bash Tab completion offers matching folder names` | add the name to the expected result |
   | an entry placed before an existing one | `unknown command lists known commands` | move it to the end |

6. Optional: to have the tests cover your tool by name, add it to:

   - the list of required built-ins in `internal/config/commands_test.go`
   - the stub tools and the "starts it inside the target" loop in `test/shell/test_dc.sh`
   - the same two places in `test/shell/dc.Tests.ps1`

7. Add a row for the tool to the table under [Commands](#commands), linking its home page.

8. Commit, push, and open a pull request. Say which operating systems you tried it on.

Installed copies of dc get the new command only after a release that includes it, followed by `dc --update`.

#### What gets accepted

Entries ship to every user and run on their machines, so each pull request is reviewed with that in mind:

- It starts one well-known, publicly documented developer tool, by that tool's own program name.
- No shells, downloaders, `sudo` or `rm` (the test rejects them), and no flags that switch off the tool's confirmations or sandbox. Put personal shortcuts like that in your own `commands` file.
- It must not change what an existing command does.

#### Just for yourself

No pull request needed: put a line in your `commands` file (see [Configuration](#configuration)), for example `aider=` to run `aider` with no arguments.

### Bigger changes

Bug reports and ideas are welcome as [issues](https://github.com/debarjunthakur/dc/issues). Please open one before a large change, so the design can be agreed first.

| Where | What is there |
|---|---|
| `_.json`, `commands.go` | the built-in commands |
| `cmd/dc-helper` | the command-line program |
| `internal/index` | scanning, the cache file, lookup and ranking |
| `internal/watch`, `internal/ipc` | the background watcher and how the shell talks to it |
| `internal/service` | systemd, launchd and Task Scheduler |
| `internal/config` | folders, settings files, the command list |
| `shell/` | the `dc` function for bash/zsh and PowerShell |
| `install/` | installers, including update and uninstall |
| `test/` | integration, shell, installer and service tests |

Guidelines: keep bash/zsh and PowerShell behaving the same; add a test with each change; prefer the standard library to a new dependency; nothing may send data anywhere or need admin rights; note design choices in [docs/DECISIONS.md](docs/DECISIONS.md). Every push and pull request runs the tests on Linux, macOS and Windows.

## Manual build and test

```sh
go build -o dc-helper ./cmd/dc-helper
go test ./...                              # unit + watcher integration tests
bash test/shell/test_dc.sh bash            # also: zsh test/shell/test_dc.sh zsh
bash test/linux/installer_test.sh          # installer in a clean HOME against a fake release
pwsh -File test/windows/installer_test.ps1 # Windows installer (also powershell.exe); refuses if dc is installed
Invoke-Pester test/shell/dc.Tests.ps1      # PowerShell function (Pester 5+)
docker build -f test/linux/Dockerfile -t dc-test . && docker run --rm dc-test
go run ./test/bench -n 1000000             # scan and lookup timings
```

Releases: push a tag like `v0.2.0`; `.github/workflows/release.yml` tests, cross-compiles for windows, darwin and linux on amd64 and arm64, and attaches the binaries and `checksums.txt`. Design choices and their reasons: [docs/DECISIONS.md](docs/DECISIONS.md).
