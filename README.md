# hpt

Jump to any project folder by name, or open an editor or AI coding agent in it, from any shell on Windows, macOS and Linux.

```text
hpt api                 # go to the folder called "api" (picker if several)
hpt code api            # open it in VS Code, then ask whether this shell should go there too
hpt claude api          # start Claude Code in it
hpt opencode api        # start opencode in it
hpt codex api           # start Codex CLI in it
hpt agy api             # start Antigravity CLI in it
hpt nano .              # run nano in the current folder
hpt ignore AppData      # never index folders called AppData again
hpt --update            # update hpt to the latest release
hpt ..                  # same as cd .. (also hpt ../.., hpt ~, hpt -, hpt /any/path)
```

Want your own tool in there (`hpt aider api`, `hpt cursor api`, ...)? One line in [`_.json`](_.json) makes it work; [Contributing](#contributing) lists everything a pull request needs.

Folders only: hpt never indexes or matches files. A small background watcher keeps the index current, so a folder you create now is findable about a quarter of a second later. There are no delays, animations or countdowns, and no telemetry: the only network access is downloading hpt when you install it or run `hpt --update`.

## Install

macOS and Linux:

```sh
curl -fsSL https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.sh | sh
```

Windows (PowerShell 5.1 or 7):

```powershell
irm https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.ps1 | iex
```

Open a new terminal afterwards. The installer needs **no admin rights**. It first asks whether you want **auto** or **manual**:

| | Auto | Manual |
|---|---|---|
| What it does | Lists everything it will do (folders to index, the service or task and its name, how to undo it), asks `Go ahead? [y/N]`, then installs, adds the shell function, builds the index and starts the watcher. | Shows each command and what it does and runs it only if you answer `y`. |
| Background watcher | Yes: systemd user service / launchd LaunchAgent / Task Scheduler task | **No.** New folders are not found until you run `hpt-helper scan` again (or later run `hpt-helper service install`). |

Pass the choice up front: `... | sh -s -- --manual` and `... | sh -s -- --auto`; on Windows `& ([scriptblock]::Create((irm <url>))) -Manual`. Other flags: `--yes`/`-Yes` (no questions, for scripts), `--no-service`/`-NoService` (auto without the watcher), `--uninstall`/`-Uninstall`. Questions are read from the terminal, so piping into `sh` works; with no terminal and no `--yes` the installer changes nothing.

What it changes:

- Downloads `hpt-helper` for your OS and CPU (amd64 or arm64) from the latest GitHub Release and **verifies its SHA-256** against the release's `checksums.txt`; a mismatch aborts.
- Installs to `~/.local/bin` (Windows: `%LOCALAPPDATA%\hpt`, which also holds `hpt-watcher.exe`) and puts it on your PATH.
- Adds one marked block to your shell profiles (`~/.bashrc`, `~/.zshrc`; both PowerShell `profile.ps1` files). Re-running never duplicates it. On Windows it sets the current-user execution policy to `RemoteSigned` only if the policy would otherwise block your profile.
- Pin a version with `HPT_VERSION=v1.0.0`; choose the folders to index with `HPT_ROOTS=/path/a:/path/b` (Windows: semicolons).

**Coming from `dc`?** `dc` is now called `hpt`, with no `dc` alias: run the installer above again. It lists the old install and, if you say yes, removes its service, profile lines and programs, and copies your `roots`, `exclude` and `commands` files without overwriting any.

## Update

```sh
hpt --update
```

It downloads the latest [GitHub Release](https://github.com/debarjunthakur/hpt/releases), verifies its SHA-256, replaces `hpt-helper` and the shell function, and restarts the watcher if you have one. Your profiles, settings and index stay as they are. If you already have the latest release it says so and changes nothing. Open a new terminal afterwards. It runs the installer's update mode, fetched from this repository's `main` branch.

`hpt --update` arrived in 0.2.0. To update from 0.1.0, run this once:

```sh
curl -fsSL https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.sh | sh -s -- --update
```

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.ps1))) -Update
```

If you installed with `HPT_INSTALL_DIR`, set it for that one command too (`hpt --update` finds the folder by itself).

### Unsigned binaries (SmartScreen and Gatekeeper)

The binaries are not code-signed. Installing with the commands above downloads them with `curl`/PowerShell, which does not attach the "downloaded from the internet" mark, so neither warning normally appears. If you download a binary in a **browser** instead:

- **Windows SmartScreen** ("Windows protected your PC"): click **More info**, then **Run anyway**. Or run `Unblock-File hpt-helper.exe`.
- **macOS Gatekeeper** ("cannot be opened because the developer cannot be verified"): right-click the file, choose **Open**, then **Open**; or run `xattr -d com.apple.quarantine hpt-helper`.

Check a download yourself with `sha256sum -c checksums.txt` (macOS: `shasum -a 256 -c checksums.txt`) or `Get-FileHash`.

## Use

| Command | What happens |
|---|---|
| `hpt` | go to your home folder |
| `hpt NAME` | go to the folder called `NAME`. One match: immediate. Several: a list you move through with the arrows, `j`/`k`, the mouse or number keys; Enter or a click chooses, Esc, `q` or Ctrl-C cancels. Where the terminal cannot do that it becomes a numbered prompt. |
| `hpt COMMAND TARGET` | run `COMMAND` in `TARGET` as a child process; your shell stays where it is (see [Commands](#commands)) |
| `hpt ignore NAME...` | never index folders called `NAME` again (see [Ignoring folders](#ignoring-folders)) |
| `hpt PATH` | exactly like `cd PATH`: `hpt ..`, `hpt ../..`, `hpt ~`, `hpt -` (previous folder), `hpt /abs/path`. In bash and zsh also `hpt -P PATH` and `hpt -L PATH`. (The older spelling `hpt cd PATH` still works.) |
| `hpt --update` | update to the latest release (see [Update](#update)) |
| `hpt --help` | usage |

**Targets.** A *path-like* target is a literal path relative to the current folder and never touches the index: `.`, `..`, `../..`, `~`, anything starting with `/` or `\`, anything containing a slash (Windows also `C:`). Any other word is looked up by name. Matching is by folder name, case-insensitive, best tier first: exact, then prefix, then substring, then fuzzy subsequence (`zbra` finds `zebra-crossing`).

### Commands

`hpt COMMAND TARGET` starts a tool inside a folder. `TARGET` is a name or a path: `hpt claude api`, `hpt opencode .`, `hpt nano ../notes`.

| Command | Runs inside the folder | Tool |
|---|---|---|
| `code` | `code .` | Visual Studio Code |
| `nano` | `nano` | nano |
| `vi` | `vi` | vi or Vim |
| `claude` | `claude` | [Claude Code](https://claude.com/claude-code) |
| `opencode` | `opencode` | [opencode](https://opencode.ai) |
| `codex` | `codex` | [OpenAI Codex CLI](https://github.com/openai/codex) |
| `agy` | `agy` | [Antigravity CLI](https://antigravity.google) |

hpt does not install these tools: the program must already be on your PATH. Terminal tools such as `claude`, `opencode`, `codex` and `agy` take over the current terminal; when you quit them you are back in your shell.

- The list comes from [`_.json`](_.json). `hpt-helper commands` prints what your install has, including your own.
- For commands only you need, use the `commands` file (see [Configuration](#configuration)). For tools others use too, [add them to `_.json`](#contributing).
- A command word with no target is a folder name: `hpt claude` goes to a folder called `claude`. `cd` and `ignore` are reserved.
- An unknown first word followed by a target is an error that lists the known commands.

### Resume

`hpt resume api` goes to `api` and continues the agent session you last had there, with that agent's own resume command:

| Agent | `hpt resume` runs |
|---|---|
| `claude` | `claude --continue` |
| `codex` | `codex resume --last` |
| `opencode` | `opencode --continue` |
| `agy` | `agy --continue` |

- `hpt resume` on its own lists up to 20 folders you used agents in, newest first, with the agent. Folders that no longer exist are left out.
- hpt notes the folder and agent *before* the agent starts, so a crash or a reboot loses nothing. Only agent commands are noted: opening the folder in an editor afterwards does not change it.
- No note for a folder yet? You are asked which installed agent to use. In a script that is an error.
- If the agent cannot resume, hpt does not try anything else; it says how to start a new session (`hpt claude api`).
- A line in your `commands` file changes how a command *starts*, never its resume command.
- `resume` is a reserved word: reach a folder of that name with `hpt ./resume` or `hpt cd resume`.

### Several folders at once

```sh
hpt claude api web infra     # one tab or window each
hpt resume api web infra     # each with the agent you last used there
hpt code api web             # editors open their own windows
```

Every folder and choice is settled first: if one is not found, or you cancel a list, nothing opens. Your current shell stays where it is, so `--cd` is refused here.

Terminal tools get the first of these that works:

1. Inside tmux, zellij or screen: a new window or tab each.
2. Tabs in the terminal you are in (see [Supported shells and terminals](#supported-shells-and-terminals)).
3. A desktop session, not over SSH: new windows.
4. tmux installed: a new session with one window each, attached.
5. Always: one after another in this terminal, naming the next and offering to stop.

A tab stays open with a shell in that folder when the tool exits. The tool sees the `PATH` of the shell you typed in (so npm-installed tools are found); other environment variables are whatever a new tab normally gets.

### Remembering your choice

When several folders match `hpt COMMAND NAME` and you pick one, hpt asks:

```text
Open this folder every time? [y/N]
```

After `y`, `hpt code api` opens that folder straight away and says so. Each command and name has its own choice. `hpt code api --no-default` forgets it, shows the list again and runs your new pick. Nothing is asked or saved in scripts, and plain `hpt NAME` and paths are never remembered. If the saved folder disappears, you get the list again.

### The editor question

`hpt code api` runs `code .` inside `api` as a child process, so your shell's folder does not change. When the command finishes, and only if the shell is interactive, you are asked:

```text
Do you want that location opened in this shell session as well? [y/N]
```

`y` changes the shell to that folder; Enter or `n` leaves it. It is never asked in scripts or when stdin is not a terminal. Skip the question with:

- `--cd` - always change the shell's folder afterwards: `hpt --cd code api`
- `--no-cd` - never change it: `hpt code api --no-cd`

### Ignoring folders

```sh
hpt ignore AppData                 # several at once: hpt ignore build "My Backups"
```

Every folder with that name, anywhere under your roots, and everything inside it, leaves the index at once and is never indexed again. The whole folder name must match, ignoring case (`hpt ignore AppData` keeps `appdata-notes`). It takes names, not paths. The names are added to the `exclude` file (see Configuration), and a running watcher is restarted to pick them up. To undo, delete the line from that file, then run `hpt-helper service restart` and `hpt-helper scan`.

`hpt ignore` with nothing after it means "go to the folder called ignore"; `hpt-helper ignore` prints where the list is.

### Tab completion and suggestions

- **bash, zsh:** Tab completes folder names and command names; after `cd` or for path-like words it completes directories.
- **PowerShell 5.1 and 7:** Tab completion via `Register-ArgumentCompleter`. On PowerShell 7.2+ with PSReadLine you also get inline predictions of folder names; this is set up right after the first prompt appears so it never slows startup, and is skipped on older versions.

## Configuration

Settings live in `~/.config/hpt/` (Windows: `%USERPROFILE%\.hpt\`). All files are plain text, one entry per line, `#` starts a comment.

| File / variable | Meaning | Default |
|---|---|---|
| `HPT_ROOTS` | folders to index, colon-separated (Windows: semicolon); overrides `roots` | - |
| `roots` | folders to index, one per line | your home folder |
| `exclude` | extra folder names never indexed or entered (`hpt ignore` adds to it) | built in: `node_modules .git .cache .npm .Trash dist target` |
| `commands` | your own commands for `hpt COMMAND TARGET`: `name` runs `name .`; `name=args` runs `name args` (may be empty). A line here wins over a built-in of the same name | built-ins from `_.json` |
| `defaults` | the folders you chose with "Open this folder every time?"; written by hpt (command, name, folder) | - |

Example `commands`, one per line: `idea` (runs `idea .`), `claude=--continue` (`hpt claude api` now runs `claude --continue`), `nano=-l`. After changing `roots`, run `hpt-helper service restart`.

The index cache, watcher log and socket live in `%LOCALAPPDATA%\hpt`, `~/Library/Application Support/hpt` or `$XDG_CONFIG_HOME/hpt` (`~/.config/hpt`). `HPT_DATA_DIR` and `HPT_CONFIG_DIR` relocate them.

### hpt-helper

```text
hpt-helper scan                       rebuild the index now
hpt-helper query [--limit N] [--all] NAME
hpt-helper complete [--limit N] PREFIX    "name<TAB>path" lines
hpt-helper ignore NAME...             never index folders with these names
hpt-helper commands                   "name<TAB>run<TAB>about" for every command
hpt-helper watch                      run the watcher in the foreground
hpt-helper status                     roots, cache, watcher state
hpt-helper service install|remove|restart|stop|status
hpt-helper --uninstall [--yes]
hpt-helper --version | --help
```

## How the watcher works

`hpt-helper watch` keeps the index in memory and answers the shell over a Unix socket (macOS/Linux) or a named pipe (Windows); without it, `hpt-helper` reads the cache file directly (about 0.2-0.3 s for a million folders).

- Folder create, rename and delete events are grouped for 200 ms; a new folder's whole subtree is rescanned, because its contents may already exist.
- At start it serves the cache at once, then rescans in the background to catch changes made while it was off. After the computer sleeps it runs a catch-up scan.
- **Linux** uses inotify, one watch per folder. If `fs.inotify.max_user_watches` is too low, the watcher says so in `watcher.log` and `hpt-helper status`, and falls back to a rescan every 2 minutes. To raise the limit yourself: `echo 'fs.inotify.max_user_watches=524288' | sudo tee /etc/sysctl.d/60-hpt.conf && sudo sysctl --system`. hpt never does this itself.
- **macOS** uses kqueue (one file descriptor per folder); past the descriptor limit it falls back to the same periodic rescan. **Windows** uses one recursive `ReadDirectoryChangesW` per root: no per-folder limit.
- It runs as a per-user service, no admin needed: a **systemd user service** `hpt-watcher.service`, a **launchd LaunchAgent** `io.github.debarjunthakur.hpt-watcher`, or a **Task Scheduler task** `hpt-watcher` that runs at logon through the window-less `hpt-watcher.exe`. Log: `watcher.log` in the data folder.

Measured on this repo's test machines (1,000,000 folders): scan 22-26 s cold (6-12 s warm), cache load 0.2-0.3 s, exact/prefix lookup under 1 ms in memory (about 5 ms through the CLI and the watcher), substring 10-17 ms, fuzzy 30-43 ms, and a new folder searchable after about 240 ms.

## Uninstall

```sh
curl -fsSL https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.sh | sh -s -- --uninstall
```

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.ps1))) -Uninstall
```

It lists what it will remove and asks first. It removes the service or task, the profile lines, the binaries and the cache. Your `roots`, `exclude` and `commands` files are kept. (`hpt-helper --uninstall` alone removes the service and cache.)

## Contributing

Contributions are welcome. The easiest and most useful one is teaching hpt about a tool you use.

### Add a command to `_.json`

[`_.json`](_.json) at the top of the repository is the list of every built-in `hpt COMMAND TARGET`. It is compiled into `hpt-helper`, and the bash, zsh and PowerShell functions, Tab completion and error messages all read it from there. One line in this file is enough to make a new tool work, with no Go or shell code. A pull request also adds a row to the [Commands](#commands) table, and some names need a test updated (step 5).

Each entry has three fields, all required:

| Field | Meaning | Rules |
|---|---|---|
| `name` | the word typed after `hpt` | lowercase letters, digits and `-`; unique; not `cd` or `ignore` |
| `run` | what runs, with the target folder as its working directory | the program's name as found on PATH, then any arguments, separated by single spaces |
| `about` | what it does | one short line |

How to write `run`:

| The tool | `run` | `hpt NAME api` does, inside `api` |
|---|---|---|
| is a terminal app that works on the current folder | `"aider"` | `aider` |
| needs to be told which folder to open | `"code ."` | `code .` |
| needs flags | `"mytool --here ."` | `mytool --here .` |
| has a program name that differs from the word you want to type | `name` `"cursor"`, `run` `"cursor-agent"` | `cursor-agent` |

There are no quotes, variables, pipes, `&&` or paths: `run` is split on spaces and the program is started directly. The same entry must work on Windows, macOS and Linux.

#### Walkthrough: adding `aider`

1. Fork the repository on GitHub, then clone your fork and make a branch:

   ```sh
   git clone https://github.com/YOUR-NAME/hpt
   cd hpt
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

4. Try it for real, with the tool installed. This uses your build in the current terminal only and leaves your installed hpt alone:

   ```sh
   # bash or zsh
   go build -o hpt-helper ./cmd/hpt-helper
   export HPT_HELPER=$PWD/hpt-helper
   . shell/hpt.sh
   "$HPT_HELPER" commands   # aider is listed
   hpt aider .              # aider starts here
   ```

   ```powershell
   # PowerShell
   go build -o hpt-helper.exe ./cmd/hpt-helper
   $env:HPT_HELPER = "$PWD\hpt-helper.exe"
   . .\shell\hpt.ps1
   & $env:HPT_HELPER commands
   hpt aider .
   ```

   `hpt aider .` fails with an error if the tool itself is not installed.

5. Run all the tests, as CI does:

   ```sh
   go vet ./...
   go test ./...
   bash test/shell/test_hpt.sh bash
   zsh test/shell/test_hpt.sh zsh      # if you have zsh
   ```

   ```powershell
   Invoke-Pester test/shell/hpt.Tests.ps1   # needs Pester 5.5 or newer
   ```

   `aider` needs no test changes to pass the Go and bash tests. Some other additions do, because `test/shell/test_hpt.sh` expects exact Tab completion results:

   | Your change | Failing check | What to do |
   |---|---|---|
   | a name starting with `co` | `bash Tab completion offers commands and folders` | add the name to the expected list |
   | a name starting with `al` | `bash Tab completion offers matching folder names` | add the name to the expected result |
   | an entry placed before an existing one | `unknown command lists known commands` | move it to the end |

6. Optional: to have the tests cover your tool by name, add it to:

   - the list of required built-ins in `internal/config/commands_test.go`
   - the stub tools and the "starts it inside the target" loop in `test/shell/test_hpt.sh`
   - the same two places in `test/shell/hpt.Tests.ps1`

7. Add a row for the tool to the table under [Commands](#commands), linking its home page.

8. Commit, push, and open a pull request. Say which operating systems you tried it on.

Installed copies of hpt get the new command only after a release that includes it, followed by `hpt --update`.

#### What gets accepted

Entries ship to every user and run on their machines, so each pull request is reviewed with that in mind:

- It starts one well-known, publicly documented developer tool, by that tool's own program name.
- No shells, downloaders, `sudo` or `rm` (the test rejects them), and no flags that switch off the tool's confirmations or sandbox. Put personal shortcuts like that in your own `commands` file.
- It must not change what an existing command does.

#### Just for yourself

No pull request needed: put a line in your `commands` file (see [Configuration](#configuration)), for example `aider=` to run `aider` with no arguments.

### Bigger changes

Bug reports and ideas are welcome as [issues](https://github.com/debarjunthakur/hpt/issues). Please open one before a large change, so the design can be agreed first.

| Where | What is there |
|---|---|
| `_.json`, `commands.go` | the built-in commands |
| `cmd/hpt-helper` | the command-line program |
| `internal/index` | scanning, the cache file, lookup and ranking |
| `internal/watch`, `internal/ipc` | the background watcher and how the shell talks to it |
| `internal/service` | systemd, launchd and Task Scheduler |
| `internal/config` | folders, settings files, the command list |
| `shell/` | the `hpt` function for bash/zsh and PowerShell |
| `install/` | installers, including update and uninstall |
| `test/` | integration, shell, installer and service tests |

Guidelines: keep bash/zsh and PowerShell behaving the same; add a test with each change; prefer the standard library to a new dependency; nothing may send data anywhere or need admin rights; note design choices in [docs/DECISIONS.md](docs/DECISIONS.md). Every push and pull request runs the tests on Linux, macOS and Windows.

## Manual build and test

```sh
go build -o hpt-helper ./cmd/hpt-helper
go test ./...                              # unit + watcher integration tests
bash test/shell/test_hpt.sh bash            # also: zsh test/shell/test_hpt.sh zsh
bash test/linux/installer_test.sh          # installer in a clean HOME against a fake release
pwsh -File test/windows/installer_test.ps1 # Windows installer (also powershell.exe); refuses if hpt is installed
Invoke-Pester test/shell/hpt.Tests.ps1      # PowerShell function (Pester 5+)
docker build -f test/linux/Dockerfile -t hpt-test . && docker run --rm hpt-test
go run ./test/bench -n 1000000             # scan and lookup timings
```

Releases: push a tag like `v0.2.0`; `.github/workflows/release.yml` tests, cross-compiles for windows, darwin and linux on amd64 and arm64, and attaches the binaries and `checksums.txt`. Design choices and their reasons: [docs/DECISIONS.md](docs/DECISIONS.md).
