# hpt installer for Windows (PowerShell 5.1 and 7+). No admin rights needed.
#   irm https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.ps1 | iex
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.ps1))) -Manual
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.ps1))) -Uninstall
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.ps1))) -Update
# Options: -Auto, -Manual (confirm each step, no background task), -NoService (auto, but no background task),
#          -Update (replace an installed hpt with the latest release; what hpt --update runs),
#          -Uninstall, -Yes (no questions, for scripts)
# Environment: HPT_BASE_URL, HPT_VERSION, HPT_INSTALL_DIR, HPT_ROOTS (semicolon separated).
# Testing hooks: HPT_PROFILES (semicolon separated profile files to edit), HPT_SKIP_PATH=1 (leave the user PATH alone),
# HPT_BASH_HOME (where Git Bash's start-up files are, instead of your home folder).
param([switch]$Auto, [switch]$Manual, [switch]$Uninstall, [switch]$Yes, [switch]$NoService, [switch]$Update)

# Everything runs inside this block so nothing leaks into your session when piped to iex.
& {
$HptState = @{ Mode = ''; Steps = @(); Helper = ''; Migrate = $false }
$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
# Windows PowerShell started from PowerShell 7 through another program (Git Bash, say) inherits 7's
# module path and then cannot load its own modules.
if ($PSVersionTable.PSVersion.Major -le 5) {
    $env:PSModulePath = @($env:PSModulePath -split ';' | Where-Object { $_ -notmatch '\\PowerShell\\|Microsoft\.PowerShell_' }) -join ';'
}

$Repo = if ($env:HPT_REPO) { $env:HPT_REPO } else { 'debarjunthakur/hpt' }
$Base = if ($env:HPT_BASE_URL) { $env:HPT_BASE_URL }
        elseif ($env:HPT_VERSION) { "https://github.com/$Repo/releases/download/$($env:HPT_VERSION)" }
        else { "https://github.com/$Repo/releases/latest/download" }
$InstallDir = if ($env:HPT_INSTALL_DIR) { $env:HPT_INSTALL_DIR } else { Join-Path $env:LOCALAPPDATA 'hpt' }
$MarkBegin = '# >>> hpt >>>'
$MarkEnd = '# <<< hpt <<<'
$HptState.Mode = if ($Uninstall) { 'uninstall' } elseif ($Update) { 'update' } elseif ($Manual) { 'manual' } elseif ($Auto) { 'auto' } else { '' }

function Say([string]$Text) { Write-Host $Text }
function Fail([string]$Text) { throw "hpt installer: $Text" }

function Test-HasConsole { return -not [Console]::IsInputRedirected }

# Ask returns $true on y/yes. With -Yes it answers yes; with no terminal it refuses.
function Ask([string]$Prompt) {
    if ($Yes) { return $true }
    if (-not (Test-HasConsole)) { Fail 'no terminal to ask on; re-run with -Yes to proceed without questions' }
    $answer = Read-Host $Prompt.TrimEnd()
    return $answer -match '^(y|yes)$'
}

# Confirm-Plan is like Ask, but Enter means yes.
function Confirm-Plan([string]$Prompt) {
    if ($Yes) { return $true }
    if (-not (Test-HasConsole)) { Fail 'no terminal to ask on; re-run with -Yes to proceed without questions' }
    $answer = Read-Host $Prompt.TrimEnd()
    return ($null -ne $answer) -and ($answer.Trim() -match '^(y|yes)?$')
}

function Select-Mode {
    if ($HptState.Mode) { return }
    if ($Yes) { $HptState.Mode = 'auto'; return }
    if (-not (Test-HasConsole)) { Fail 'no terminal to ask on; re-run with -Auto -Yes (or -Manual -Yes)' }
    Say 'Install hpt automatically, or step by step?'
    Say '  [a] Auto    - install, set up PowerShell, and start the background watcher (Task Scheduler, no admin)'
    Say '  [m] Manual  - show each command and run it only when you say so; no background task'
    $answer = Read-Host 'Choose [a/m]'
    switch -regex ($answer) {
        '^(a|auto)$' { $HptState.Mode = 'auto' }
        '^(m|manual)$' { $HptState.Mode = 'manual' }
        default { Fail 'nothing changed: please answer a or m' }
    }
}

function Get-Arch {
    $a = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    switch ($a) {
        'AMD64' { return 'amd64' }
        'ARM64' { return 'arm64' }
        default { Fail "unsupported CPU $a (need amd64 or arm64)" }
    }
}

function Get-HptFile([string]$Url, [string]$Dest) {
    if ($Url.StartsWith('file://')) { Copy-Item -LiteralPath ([Uri]$Url).LocalPath -Destination $Dest; return }
    Invoke-WebRequest -Uri $Url -OutFile $Dest -UseBasicParsing
}

function Get-ListedSum([string]$Name, [string]$Sums) {
    $line = Get-Content -LiteralPath $Sums | Where-Object { ($_ -split '\s+')[1] -in @($Name, "*$Name") } | Select-Object -First 1
    if (-not $line) { Fail "no checksum listed for $Name in checksums.txt" }
    return ($line -split '\s+')[0].ToLower()
}

# Test-Sum aborts unless FILE matches the checksum listed for NAME in the checksums file.
function Test-Sum([string]$File, [string]$Name, [string]$Sums) {
    $want = Get-ListedSum $Name $Sums
    $got = (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLower()
    if ($want -ne $got) {
        Remove-Item -LiteralPath $File -Force
        Fail "checksum mismatch for $Name (expected $want, got $got); nothing was installed"
    }
    Say "  checksum ok: $got"
}

function Get-ProfileFiles {
    if ($env:HPT_PROFILES) { return @($env:HPT_PROFILES -split ';' | Where-Object { $_ }) }
    $docs = [Environment]::GetFolderPath('MyDocuments')
    return @((Join-Path $docs 'WindowsPowerShell\profile.ps1'), (Join-Path $docs 'PowerShell\profile.ps1'))
}

$Utf8Bom = New-Object System.Text.UTF8Encoding($true)

function Remove-ProfileBlock([string]$File, [string]$Begin = $MarkBegin, [string]$End = $MarkEnd, $Encoding = $Utf8Bom) {
    if (-not (Test-Path -LiteralPath $File)) { return }
    $text = [IO.File]::ReadAllText($File)
    $clean = [regex]::Replace($text, '(?s)' + [regex]::Escape($Begin) + '.*?' + [regex]::Escape($End) + '\r?\n?', '')
    if ($clean -ne $text) { [IO.File]::WriteAllText($File, $clean, $Encoding) }
}

# --- Git Bash -------------------------------------------------------------------

$BashHome = if ($env:HPT_BASH_HOME) { $env:HPT_BASH_HOME } else { $HOME }
$Utf8Plain = New-Object System.Text.UTF8Encoding($false) # bash trips over a byte-order mark

function Test-GitBash {
    $git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $places = @(if ($git) { Split-Path $git.Source }) + @("$env:ProgramFiles\Git", "$env:LOCALAPPDATA\Programs\Git")
    foreach ($place in $places) {
        for ($d = $place; $d; $d = Split-Path $d) {
            if (Test-Path -LiteralPath (Join-Path $d 'git-bash.exe')) { return $true }
        }
    }
    return $false
}

# .bashrc, and .bash_profile when you have one (Git Bash starts as a login shell)
function Get-BashFiles {
    Join-Path $BashHome '.bashrc'
    $login = Join-Path $BashHome '.bash_profile'
    if (Test-Path -LiteralPath $login) { $login }
}

function Add-BashBlock([string]$File, [string]$DataDir) {
    Remove-ProfileBlock $File $MarkBegin $MarkEnd $Utf8Plain
    $text = if (Test-Path -LiteralPath $File) { [IO.File]::ReadAllText($File) } else { '' }
    if ($text -and -not $text.EndsWith("`n")) { $text += "`n" }
    $bin = $InstallDir.Replace("'", "'\''")
    $script = (Join-Path $DataDir 'hpt.sh').Replace('\', '/').Replace("'", "'\''")
    $block = "$MarkBegin`ncase `":`$PATH:`" in *`":`$(cygpath -u '$bin'):`"*) ;; *) PATH=`"`$PATH:`$(cygpath -u '$bin')`" ;; esac`n[ -f '$script' ] && . '$script'`n$MarkEnd`n"
    [IO.File]::WriteAllText($File, $text + $block, $Utf8Plain)
}

function Write-BashScript([string]$Helper, [string]$DataDir) {
    New-Item -ItemType Directory -Force $DataDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $DataDir 'hpt.sh'), (((& $Helper init bash) -join "`n") + "`n"), $Utf8Plain)
}

function Get-DataDir([string]$Helper) { return ((& $Helper paths) | Where-Object { $_ -like 'data *' } | Select-Object -First 1).Substring(5) }

function Get-ShellsFound {
    $found = @('PowerShell')
    if (Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue) { $found = @('PowerShell 5.1', 'PowerShell 7') }
    if (Test-GitBash) { $found += 'Git Bash' }
    return ($found -join ', ')
}

function Add-ProfileBlock([string]$File, [string]$HptScript) {
    Remove-ProfileBlock $File
    $dir = Split-Path -Parent $File
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $text = if (Test-Path -LiteralPath $File) { [IO.File]::ReadAllText($File) } else { '' }
    if ($text -and -not $text.EndsWith("`n")) { $text += "`r`n" }
    $block = "$MarkBegin`r`nif (Test-Path -LiteralPath '$HptScript') { . '$HptScript' }`r`n$MarkEnd`r`n"
    [IO.File]::WriteAllText($File, $text + $block, $Utf8Bom)
}

function Update-UserPath([string]$Dir, [bool]$Add) {
    if ($env:HPT_SKIP_PATH -eq '1') { return }
    $current = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($current -split ';' | Where-Object { $_ -and ($_.TrimEnd('\') -ne $Dir.TrimEnd('\')) })
    if ($Add) { $parts = @($Dir) + $parts }
    [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
}

# --- the old name: hpt used to be called dc -------------------------------------

$OldBegin = '# >>> dc (directory commander) >>>'
$OldEnd = '# <<< dc <<<'
$OldDir = if ($env:DC_INSTALL_DIR) { $env:DC_INSTALL_DIR } else { Join-Path $env:LOCALAPPDATA 'dc' }
$OldSettings = if ($env:DC_CONFIG_DIR) { $env:DC_CONFIG_DIR } else { Join-Path $HOME '.dc' }

function Test-OldTask { cmd /c 'schtasks /Query /TN dc-watcher >nul 2>&1'; return ($LASTEXITCODE -eq 0) }
function Get-OldProfiles { return @(Get-ProfileFiles | Where-Object { (Test-Path -LiteralPath $_) -and [IO.File]::ReadAllText($_).Contains($OldBegin) }) }
function Get-OldSettingsFiles { return @('roots', 'exclude', 'commands' | ForEach-Object { Join-Path $OldSettings $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }) }

function Get-OldInstall {
    foreach ($f in 'dc-helper.exe', 'dc-watcher.exe', 'dc.ps1') { $p = Join-Path $OldDir $f; if (Test-Path -LiteralPath $p) { $p } }
    if (Test-OldTask) { "the Task Scheduler task 'dc-watcher'" }
    foreach ($p in Get-OldProfiles) { "$p (the dc lines in it)" }
    foreach ($p in Get-OldSettingsFiles) { "$p (copied to hpt, and kept)" }
}

function Copy-OldSettings([string]$To) {
    New-Item -ItemType Directory -Force $To | Out-Null
    foreach ($f in Get-OldSettingsFiles) {
        $target = Join-Path $To (Split-Path -Leaf $f)
        if (-not (Test-Path -LiteralPath $target)) { Copy-Item -LiteralPath $f $target }
    }
}

function Remove-OldInstall {
    $old = Join-Path $OldDir 'dc-helper.exe'
    if (Test-Path -LiteralPath $old) { # the old program removes its own task and cache
        & $old --uninstall --yes
        if ($LASTEXITCODE -ne 0) { Say '  (old dc could not remove everything)' }
    }
    if (Test-OldTask) { cmd /c 'schtasks /End /TN dc-watcher >nul 2>&1 & schtasks /Delete /TN dc-watcher /F >nul 2>&1' }
    foreach ($p in Get-OldProfiles) { Remove-ProfileBlock $p $OldBegin $OldEnd }
    Update-UserPath $OldDir $false
    foreach ($f in 'dc-helper.exe', 'dc-watcher.exe', 'dc.ps1', 'dc.sh', 'index.dc', 'watcher.log') { Remove-Item -LiteralPath (Join-Path $OldDir $f) -Force -ErrorAction SilentlyContinue }
    if ((Test-Path -LiteralPath $OldDir) -and -not (Get-ChildItem -LiteralPath $OldDir -Force)) { Remove-Item -LiteralPath $OldDir -Force }
}

# --- steps ---------------------------------------------------------------------

$HptState.Steps = @()
function Add-Step([string]$What, [string]$Show, [scriptblock]$Do, $Arg = $null) { $HptState.Steps += [pscustomobject]@{ What = $What; Show = $Show; Do = $Do; Arg = $Arg } }

function Build-Steps {
    $HptState.arch = Get-Arch
    $HptState.helperAsset = "hpt-helper_windows_$($HptState.arch).exe"
    $HptState.watcherAsset = "hpt-watcher_windows_$($HptState.arch).exe"
    $HptState.tmp = Join-Path ([IO.Path]::GetTempPath()) ('hpt-install-' + [guid]::NewGuid().ToString('N'))
    $HptState.helper = Join-Path $InstallDir 'hpt-helper.exe'
    $HptState.watcher = Join-Path $InstallDir 'hpt-watcher.exe'

    Add-Step "Create $InstallDir" "New-Item -ItemType Directory -Force '$InstallDir'" { New-Item -ItemType Directory -Force $InstallDir | Out-Null; New-Item -ItemType Directory -Force $($HptState.tmp) | Out-Null }
    Add-Step "Download hpt-helper and hpt-watcher for windows/$($HptState.arch) from $Base" "Invoke-WebRequest $Base/$($HptState.helperAsset), $Base/$($HptState.watcherAsset), $Base/checksums.txt" {
        Get-HptFile "$Base/$($HptState.helperAsset)" (Join-Path $($HptState.tmp) $($HptState.helperAsset))
        Get-HptFile "$Base/$($HptState.watcherAsset)" (Join-Path $($HptState.tmp) $($HptState.watcherAsset))
        Get-HptFile "$Base/checksums.txt" (Join-Path $($HptState.tmp) 'checksums.txt')
    }
    Add-Step "Verify the downloads' SHA-256 checksums (aborts on mismatch)" "Get-FileHash -Algorithm SHA256 <each download> and compare with checksums.txt" {
        Test-Sum (Join-Path $($HptState.tmp) $($HptState.helperAsset)) $($HptState.helperAsset) (Join-Path $($HptState.tmp) 'checksums.txt')
        Test-Sum (Join-Path $($HptState.tmp) $($HptState.watcherAsset)) $($HptState.watcherAsset) (Join-Path $($HptState.tmp) 'checksums.txt')
    }
    Add-Step "Stop a running watcher, if any, so its files can be replaced" "& '$($HptState.helper)' service stop" {
        if (Test-Path -LiteralPath $($HptState.helper)) { & ($HptState.helper) service stop }
    }
    Add-Step "Install hpt-helper.exe and hpt-watcher.exe (the console-less watcher) into $InstallDir" "Copy-Item <downloads> '$InstallDir'" {
        Copy-Item (Join-Path $($HptState.tmp) $($HptState.helperAsset)) $($HptState.helper) -Force
        Copy-Item (Join-Path $($HptState.tmp) $($HptState.watcherAsset)) $($HptState.watcher) -Force
    }
    Add-Step "Add $InstallDir to your user PATH (no admin; effective in new shells)" "[Environment]::SetEnvironmentVariable('Path', '$InstallDir;...', 'User')" { Update-UserPath $InstallDir $true }

    $effective = Get-ExecutionPolicy
    if ($effective -in @('Restricted', 'Undefined')) {
        Add-Step "Allow your profile to load: set the execution policy for your user to RemoteSigned" "Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force" { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force }
    } elseif ($effective -eq 'AllSigned') {
        Say "  note: your execution policy is AllSigned, which blocks unsigned profile scripts such as hpt.ps1; hpt will not load until you change it."
    }

    Add-Step "Write the hpt PowerShell function to <data dir>\hpt.ps1" "& '$($HptState.helper)' init powershell > <data dir>\hpt.ps1" {
        $data = ((& ($HptState.helper) paths) | Where-Object { $_ -like 'data *' } | Select-Object -First 1).Substring(5)
        New-Item -ItemType Directory -Force $data | Out-Null
        & ($HptState.helper) init powershell | Set-Content -LiteralPath (Join-Path $data 'hpt.ps1') -Encoding UTF8
    }
    foreach ($p in Get-ProfileFiles) {
        Add-Step "Add the hpt block to $p, once" "Add-Content '$p' (a marked block that dot-sources hpt.ps1)" {
            param($file)
            $data = ((& ($HptState.helper) paths) | Where-Object { $_ -like 'data *' } | Select-Object -First 1).Substring(5)
            Add-ProfileBlock $file (Join-Path $data 'hpt.ps1')
        } $p
    }
    if (Test-GitBash) {
        Add-Step "Write the hpt function for Git Bash to <data dir>\hpt.sh" "& '$($HptState.helper)' init bash > <data dir>\hpt.sh" {
            Write-BashScript $HptState.helper (Get-DataDir $HptState.helper)
        }
        foreach ($b in Get-BashFiles) {
            Add-Step "Add the hpt block to $b (Git Bash), once" "append a marked block to '$b' that loads hpt.sh" {
                param($file)
                Add-BashBlock $file (Get-DataDir $HptState.helper)
            } $b
        }
    }
    if ($env:HPT_ROOTS) {
        Add-Step "Save the folders to index (HPT_ROOTS) to ~\.hpt\roots" "Set-Content ~\.hpt\roots" {
            $settings = ((& ($HptState.helper) paths) | Where-Object { $_ -like 'settings *' } | Select-Object -First 1).Substring(9)
            New-Item -ItemType Directory -Force $settings | Out-Null
            Set-Content -LiteralPath (Join-Path $settings 'roots') -Value ($env:HPT_ROOTS -split ';')
        }
    }
    if ($HptState.Migrate) {
        Add-Step "Copy your dc roots/exclude/commands files to hpt's settings folder (nothing is overwritten)" "Copy-Item '$OldSettings\*' <settings dir>" {
            Copy-OldSettings (((& ($HptState.helper) paths) | Where-Object { $_ -like 'settings *' } | Select-Object -First 1).Substring(9))
        }
    }
    Add-Step "Build the first folder index" "& '$($HptState.helper)' scan" { & ($HptState.helper) scan }
    if ($HptState.Mode -eq 'auto' -and -not $NoService) {
        Add-Step "Start the background watcher (Task Scheduler task 'hpt-watcher', runs at your logon, no admin)" "& '$($HptState.helper)' service install" {
            & ($HptState.helper) service install
            if ($LASTEXITCODE -ne 0) { Say '  (could not create the task; run hpt-helper scan to refresh the index by hand)' }
        }
    }
    if ($HptState.Migrate) { Add-Step "Remove the old dc install (task, profile lines, programs)" "& '$(Join-Path $OldDir 'dc-helper.exe')' --uninstall --yes; remove its files" { Remove-OldInstall } }
    $HptState.TmpDir = $($HptState.tmp)
}

function Invoke-Steps {
    foreach ($s in $($HptState.Steps)) {
        if ($HptState.Mode -eq 'manual') {
            Say ''
            Say $s.What
            Say "  > $($s.Show)"
            if (-not (Ask '  Run this step? [y/N] ')) { Say '  skipped'; continue }
        } else { Say $s.What }
        & ([scriptblock]$s.Do) $s.Arg | Out-Host
    }
}

function Install-Hpt {
    Select-Mode
    $old = @(Get-OldInstall)
    if ($old.Count -gt 0) {
        Say ''
        Say 'Found an old dc install (hpt is its new name):'
        foreach ($o in $old) { Say "  - $o" }
        # manual mode asks before each step anyway
        $HptState.Migrate = $HptState.Mode -eq 'manual'
    }
    Build-Steps
    Say ''
    if ($HptState.Mode -eq 'auto') {
        $roots = if ($env:HPT_ROOTS) { $env:HPT_ROOTS } else { "$HOME (your home folder; change it in ~\.hpt\roots)" }
        Say 'hpt will do the following (no admin rights needed):'
        Say "  Shells found: $(Get-ShellsFound)"
        Say "  Folders indexed: $roots"
        Say $(if ($NoService) { '  Background watcher: none (-NoService)' } else { "  Background watcher: Task Scheduler task 'hpt-watcher' (runs at logon, current user)" })
        Say '  Undo everything later: re-run this installer with -Uninstall'
        foreach ($s in $($HptState.Steps)) { Say "  - $($s.What)"; Say "      > $($s.Show)" }
        Say ''
        if (-not (Confirm-Plan 'Go ahead? [Y/n] ')) { Say 'Nothing was changed.'; return }
        if ($old.Count -gt 0 -and (Ask 'Remove it (task, profile lines, programs) and copy its settings to hpt? [y/N] ')) {
            $HptState.Migrate = $true
            $HptState.Steps = @()
            Build-Steps
        }
    } else {
        Say 'Manual mode: each step below is shown first and runs only if you say yes.'
        Say 'No background task is created, so new folders will not appear until you run: hpt-helper scan'
    }
    Invoke-Steps
    if ($($HptState.TmpDir) -and (Test-Path $($HptState.TmpDir))) { Remove-Item -Recurse -Force $($HptState.TmpDir) }
    Say ''
    Say 'Done. Open a new PowerShell window and try: hpt --help'
    Say 'If Windows SmartScreen warns about hpt-helper.exe, see the README ("unsigned binaries").'
    if ($HptState.Mode -eq 'manual') { Say 'Reminder: new folders appear only after you run: hpt-helper scan   (or start the watcher: hpt-helper service install)' }
}

# Update replaces the programs and the shell function only; profiles, PATH and settings stay.
function Update-HptInstall {
    $helper = Join-Path $InstallDir 'hpt-helper.exe'
    if (-not (Test-Path -LiteralPath $helper)) {
        if (Test-Path -LiteralPath (Join-Path $OldDir 'dc-helper.exe')) { Fail 'dc has been renamed to hpt: run the installer without -Update to move over' }
        Fail "no hpt-helper.exe in $InstallDir; run the installer without -Update"
    }
    $arch = Get-Arch
    $helperAsset = "hpt-helper_windows_$arch.exe"
    $watcherAsset = "hpt-watcher_windows_$arch.exe"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('hpt-update-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force $tmp | Out-Null
    try {
        $sums = Join-Path $tmp 'checksums.txt'
        Get-HptFile "$Base/checksums.txt" $sums
        if ((Get-FileHash -LiteralPath $helper -Algorithm SHA256).Hash.ToLower() -eq (Get-ListedSum $helperAsset $sums)) {
            Say "hpt is already up to date ($(& $helper --version))"
            return
        }
        Say "Downloading hpt for windows/$arch from $Base"
        foreach ($a in $helperAsset, $watcherAsset) {
            Get-HptFile "$Base/$a" (Join-Path $tmp $a)
            Test-Sum (Join-Path $tmp $a) $a $sums
        }
        $serviced = [bool]((& $helper service status) -match 'installed: true')
        & $helper service stop
        if ($LASTEXITCODE -ne 0) { Fail 'the running watcher did not stop; try again' }
        try {
            # hpt-helper.exe goes last: if anything fails before it, running the update again retries
            Copy-Item (Join-Path $tmp $watcherAsset) (Join-Path $InstallDir 'hpt-watcher.exe') -Force
            Copy-Item (Join-Path $tmp $helperAsset) $helper -Force
            $data = ((& $helper paths) | Where-Object { $_ -like 'data *' } | Select-Object -First 1).Substring(5)
            New-Item -ItemType Directory -Force $data | Out-Null
            & $helper init powershell | Set-Content -LiteralPath (Join-Path $data 'hpt.ps1') -Encoding UTF8
            if (Test-Path -LiteralPath (Join-Path $data 'hpt.sh')) { Write-BashScript $helper $data }
        } finally {
            if ($serviced) {
                & $helper service install | Out-Host
                if ($LASTEXITCODE -ne 0) { Say '  (could not restart the watcher; run: hpt-helper service restart)' }
            }
        }
        Say "Updated to $(& $helper --version). Open a new PowerShell window to load the new hpt function."
    } finally {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }
}

function Uninstall-Hpt {
    $helper = Join-Path $InstallDir 'hpt-helper.exe'
    Say 'This will remove:'
    Say "  - the background task 'hpt-watcher' and the index cache, via hpt-helper --uninstall"
    foreach ($p in Get-ProfileFiles) { if ((Test-Path -LiteralPath $p) -and ((Get-Content -LiteralPath $p -Raw) -like "*$MarkBegin*")) { Say "  - the hpt lines in $p" } }
    foreach ($b in Get-BashFiles) { if ((Test-Path -LiteralPath $b) -and [IO.File]::ReadAllText($b).Contains($MarkBegin)) { Say "  - the hpt lines in $b (Git Bash)" } }
    Say "  - hpt-helper.exe, hpt-watcher.exe and the shell functions in $InstallDir"
    Say "  - $InstallDir from your user PATH"
    Say 'Your roots/exclude/commands/defaults files in ~\.hpt stay where they are.'
    if (-not (Ask 'Remove all of this? [y/N] ')) { Say 'Nothing was changed.'; return }
    if (Test-Path -LiteralPath $helper) { & $helper --uninstall --yes }
    foreach ($p in Get-ProfileFiles) { Remove-ProfileBlock $p }
    foreach ($b in Get-BashFiles) { Remove-ProfileBlock $b $MarkBegin $MarkEnd $Utf8Plain }
    Update-UserPath $InstallDir $false
    foreach ($f in 'hpt-helper.exe', 'hpt-watcher.exe', 'hpt.ps1', 'hpt.sh') { Remove-Item -LiteralPath (Join-Path $InstallDir $f) -Force -ErrorAction SilentlyContinue }
    if ((Test-Path -LiteralPath $InstallDir) -and -not (Get-ChildItem -LiteralPath $InstallDir -Force)) { Remove-Item -LiteralPath $InstallDir -Force }
    Say 'hpt is removed. Open a new PowerShell window to drop the hpt function from running sessions.'
}

switch ($HptState.Mode) {
    'uninstall' { Uninstall-Hpt }
    'update' { Update-HptInstall }
    default { Install-Hpt }
}
}
