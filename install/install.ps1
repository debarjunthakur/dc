# dc installer for Windows (PowerShell 5.1 and 7+). No admin rights needed.
#   irm https://raw.githubusercontent.com/debarjunthakur/dc/main/install/install.ps1 | iex
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/debarjunthakur/dc/main/install/install.ps1))) -Manual
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/debarjunthakur/dc/main/install/install.ps1))) -Uninstall
# Options: -Auto, -Manual (confirm each step, no background task), -NoService (auto, but no background task),
#          -Uninstall, -Yes (no questions, for scripts)
# Environment: DC_BASE_URL, DC_VERSION, DC_INSTALL_DIR, DC_ROOTS (semicolon separated).
# Testing hooks: DC_PROFILES (semicolon separated profile files to edit), DC_SKIP_PATH=1 (leave the user PATH alone).
param([switch]$Auto, [switch]$Manual, [switch]$Uninstall, [switch]$Yes, [switch]$NoService)

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

$Repo = if ($env:DC_REPO) { $env:DC_REPO } else { 'debarjunthakur/dc' }
$Base = if ($env:DC_BASE_URL) { $env:DC_BASE_URL }
        elseif ($env:DC_VERSION) { "https://github.com/$Repo/releases/download/$($env:DC_VERSION)" }
        else { "https://github.com/$Repo/releases/latest/download" }
$InstallDir = if ($env:DC_INSTALL_DIR) { $env:DC_INSTALL_DIR } else { Join-Path $env:LOCALAPPDATA 'dc' }
$MarkBegin = '# >>> dc (directory commander) >>>'
$MarkEnd = '# <<< dc <<<'
$Mode = if ($Uninstall) { 'uninstall' } elseif ($Manual) { 'manual' } elseif ($Auto) { 'auto' } else { '' }

function Say([string]$Text) { Write-Host $Text }
function Fail([string]$Text) { Write-Host "dc installer: $Text" -ForegroundColor Red; throw "dc installer: $Text" }

function Test-HasConsole { return -not [Console]::IsInputRedirected }

# Ask returns $true on y/yes. With -Yes it answers yes; with no terminal it refuses.
function Ask([string]$Prompt) {
    if ($Yes) { return $true }
    if (-not (Test-HasConsole)) { Fail 'no terminal to ask on; re-run with -Yes to proceed without questions' }
    $answer = Read-Host $Prompt.TrimEnd()
    return $answer -match '^(y|yes)$'
}

function Select-Mode {
    if ($Mode) { return }
    if ($Yes) { $script:Mode = 'auto'; return }
    if (-not (Test-HasConsole)) { Fail 'no terminal to ask on; re-run with -Auto -Yes (or -Manual -Yes)' }
    Say 'Install dc automatically, or step by step?'
    Say '  [a] Auto    - install, set up PowerShell, and start the background watcher (Task Scheduler, no admin)'
    Say '  [m] Manual  - show each command and run it only when you say so; no background task'
    $answer = Read-Host 'Choose [a/m]'
    switch -regex ($answer) {
        '^(a|auto)$' { $script:Mode = 'auto' }
        '^(m|manual)$' { $script:Mode = 'manual' }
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

function Get-DcFile([string]$Url, [string]$Dest) {
    if ($Url.StartsWith('file://')) { Copy-Item -LiteralPath ([Uri]$Url).LocalPath -Destination $Dest; return }
    Invoke-WebRequest -Uri $Url -OutFile $Dest -UseBasicParsing
}

# Test-Sum aborts unless FILE matches the checksum listed for NAME in the checksums file.
function Test-Sum([string]$File, [string]$Name, [string]$Sums) {
    $line = Get-Content -LiteralPath $Sums | Where-Object { ($_ -split '\s+')[1] -in @($Name, "*$Name") } | Select-Object -First 1
    if (-not $line) { Fail "no checksum listed for $Name in checksums.txt" }
    $want = ($line -split '\s+')[0].ToLower()
    $got = (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLower()
    if ($want -ne $got) {
        Remove-Item -LiteralPath $File -Force
        Fail "checksum mismatch for $Name (expected $want, got $got); nothing was installed"
    }
    Say "  checksum ok: $got"
}

function Get-ProfileFiles {
    if ($env:DC_PROFILES) { return @($env:DC_PROFILES -split ';' | Where-Object { $_ }) }
    $docs = [Environment]::GetFolderPath('MyDocuments')
    return @((Join-Path $docs 'WindowsPowerShell\profile.ps1'), (Join-Path $docs 'PowerShell\profile.ps1'))
}

$Utf8Bom = New-Object System.Text.UTF8Encoding($true)

function Remove-ProfileBlock([string]$File) {
    if (-not (Test-Path -LiteralPath $File)) { return }
    $text = [IO.File]::ReadAllText($File)
    $clean = [regex]::Replace($text, '(?s)' + [regex]::Escape($MarkBegin) + '.*?' + [regex]::Escape($MarkEnd) + '\r?\n?', '')
    if ($clean -ne $text) { [IO.File]::WriteAllText($File, $clean, $Utf8Bom) }
}

function Add-ProfileBlock([string]$File, [string]$DcScript) {
    Remove-ProfileBlock $File
    $dir = Split-Path -Parent $File
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $text = if (Test-Path -LiteralPath $File) { [IO.File]::ReadAllText($File) } else { '' }
    if ($text -and -not $text.EndsWith("`n")) { $text += "`r`n" }
    $block = "$MarkBegin`r`nif (Test-Path -LiteralPath '$DcScript') { . '$DcScript' }`r`n$MarkEnd`r`n"
    [IO.File]::WriteAllText($File, $text + $block, $Utf8Bom)
}

function Update-UserPath([string]$Dir, [bool]$Add) {
    if ($env:DC_SKIP_PATH -eq '1') { return }
    $current = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($current -split ';' | Where-Object { $_ -and ($_.TrimEnd('\') -ne $Dir.TrimEnd('\')) })
    if ($Add) { $parts = @($Dir) + $parts }
    [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
}

# --- steps ---------------------------------------------------------------------

$script:Steps = @()
function Add-Step([string]$What, [string]$Show, [scriptblock]$Do, $Arg = $null) { $script:Steps += [pscustomobject]@{ What = $What; Show = $Show; Do = $Do; Arg = $Arg } }

function Build-Steps {
    $script:arch = Get-Arch
    $script:helperAsset = "dc-helper_windows_$script:arch.exe"
    $script:watcherAsset = "dc-watcher_windows_$script:arch.exe"
    $script:tmp = Join-Path ([IO.Path]::GetTempPath()) ('dc-install-' + [guid]::NewGuid().ToString('N'))
    $script:helper = Join-Path $InstallDir 'dc-helper.exe'
    $script:watcher = Join-Path $InstallDir 'dc-watcher.exe'

    Add-Step "Create $InstallDir" "New-Item -ItemType Directory -Force '$InstallDir'" { New-Item -ItemType Directory -Force $InstallDir | Out-Null; New-Item -ItemType Directory -Force $script:tmp | Out-Null }
    Add-Step "Download dc-helper and dc-watcher for windows/$script:arch from $Base" "Invoke-WebRequest $Base/$script:helperAsset, $Base/$script:watcherAsset, $Base/checksums.txt" {
        Get-DcFile "$Base/$script:helperAsset" (Join-Path $script:tmp $script:helperAsset)
        Get-DcFile "$Base/$script:watcherAsset" (Join-Path $script:tmp $script:watcherAsset)
        Get-DcFile "$Base/checksums.txt" (Join-Path $script:tmp 'checksums.txt')
    }
    Add-Step "Verify the downloads' SHA-256 checksums (aborts on mismatch)" "Get-FileHash -Algorithm SHA256 <each download> and compare with checksums.txt" {
        Test-Sum (Join-Path $script:tmp $script:helperAsset) $script:helperAsset (Join-Path $script:tmp 'checksums.txt')
        Test-Sum (Join-Path $script:tmp $script:watcherAsset) $script:watcherAsset (Join-Path $script:tmp 'checksums.txt')
    }
    Add-Step "Stop a running watcher, if any, so its files can be replaced" "& '$script:helper' service stop" {
        if (Test-Path -LiteralPath $script:helper) { & $script:helper service stop }
    }
    Add-Step "Install dc-helper.exe and dc-watcher.exe (the console-less watcher) into $InstallDir" "Copy-Item <downloads> '$InstallDir'" {
        Copy-Item (Join-Path $script:tmp $script:helperAsset) $script:helper -Force
        Copy-Item (Join-Path $script:tmp $script:watcherAsset) $script:watcher -Force
    }
    Add-Step "Add $InstallDir to your user PATH (no admin; effective in new shells)" "[Environment]::SetEnvironmentVariable('Path', '$InstallDir;...', 'User')" { Update-UserPath $InstallDir $true }

    $effective = Get-ExecutionPolicy
    if ($effective -in @('Restricted', 'Undefined')) {
        Add-Step "Allow your profile to load: set the execution policy for your user to RemoteSigned" "Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force" { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force }
    } elseif ($effective -eq 'AllSigned') {
        Say "  note: your execution policy is AllSigned, which blocks unsigned profile scripts such as dc.ps1; dc will not load until you change it."
    }

    Add-Step "Write the dc PowerShell function to <data dir>\dc.ps1" "& '$script:helper' init powershell > <data dir>\dc.ps1" {
        $data = ((& $script:helper paths) | Where-Object { $_ -like 'data *' } | Select-Object -First 1).Substring(5)
        New-Item -ItemType Directory -Force $data | Out-Null
        & $script:helper init powershell | Set-Content -LiteralPath (Join-Path $data 'dc.ps1') -Encoding UTF8
    }
    foreach ($p in Get-ProfileFiles) {
        Add-Step "Add the dc block to $p, once" "Add-Content '$p' (a marked block that dot-sources dc.ps1)" {
            param($file)
            $data = ((& $script:helper paths) | Where-Object { $_ -like 'data *' } | Select-Object -First 1).Substring(5)
            Add-ProfileBlock $file (Join-Path $data 'dc.ps1')
        } $p
    }
    if ($env:DC_ROOTS) {
        Add-Step "Save the folders to index (DC_ROOTS) to ~\.dc\roots" "Set-Content ~\.dc\roots" {
            $settings = ((& $script:helper paths) | Where-Object { $_ -like 'settings *' } | Select-Object -First 1).Substring(9)
            New-Item -ItemType Directory -Force $settings | Out-Null
            Set-Content -LiteralPath (Join-Path $settings 'roots') -Value ($env:DC_ROOTS -split ';')
        }
    }
    Add-Step "Build the first folder index" "& '$script:helper' scan" { & $script:helper scan }
    if ($Mode -eq 'auto' -and -not $NoService) {
        Add-Step "Start the background watcher (Task Scheduler task 'dc-watcher', runs at your logon, no admin)" "& '$script:helper' service install" {
            & $script:helper service install
            if ($LASTEXITCODE -ne 0) { Say '  (could not create the task; run dc-helper scan to refresh the index by hand)' }
        }
    }
    $script:TmpDir = $script:tmp
}

function Invoke-Steps {
    foreach ($s in $script:Steps) {
        if ($Mode -eq 'manual') {
            Say ''
            Say $s.What
            Say "  > $($s.Show)"
            if (-not (Ask '  Run this step? [y/N] ')) { Say '  skipped'; continue }
        } else { Say $s.What }
        & ([scriptblock]$s.Do) $s.Arg | Out-Host
    }
}

function Install-Dc {
    Select-Mode
    Build-Steps
    Say ''
    if ($Mode -eq 'auto') {
        $roots = if ($env:DC_ROOTS) { $env:DC_ROOTS } else { "$HOME (your home folder; change it in ~\.dc\roots)" }
        Say 'dc will do the following (no admin rights needed):'
        Say "  Folders indexed: $roots"
        Say $(if ($NoService) { '  Background watcher: none (-NoService)' } else { "  Background watcher: Task Scheduler task 'dc-watcher' (runs at logon, current user)" })
        Say '  Undo everything later: re-run this installer with -Uninstall'
        foreach ($s in $script:Steps) { Say "  - $($s.What)"; Say "      > $($s.Show)" }
        Say ''
        if (-not (Ask 'Go ahead? [y/N] ')) { Say 'Nothing was changed.'; return }
    } else {
        Say 'Manual mode: each step below is shown first and runs only if you say yes.'
        Say 'No background task is created, so new folders will not appear until you run: dc-helper scan'
    }
    Invoke-Steps
    if ($script:TmpDir -and (Test-Path $script:TmpDir)) { Remove-Item -Recurse -Force $script:TmpDir }
    Say ''
    Say 'Done. Open a new PowerShell window and try: dc --help'
    Say 'If Windows SmartScreen warns about dc-helper.exe, see the README ("unsigned binaries").'
    if ($Mode -eq 'manual') { Say 'Reminder: new folders appear only after you run: dc-helper scan   (or start the watcher: dc-helper service install)' }
}

function Uninstall-Dc {
    $helper = Join-Path $InstallDir 'dc-helper.exe'
    Say 'This will remove:'
    Say "  - the background task 'dc-watcher' and the index cache, via dc-helper --uninstall"
    foreach ($p in Get-ProfileFiles) { if ((Test-Path -LiteralPath $p) -and ((Get-Content -LiteralPath $p -Raw) -like "*$MarkBegin*")) { Say "  - the dc lines in $p" } }
    Say "  - dc-helper.exe, dc-watcher.exe and dc.ps1 in $InstallDir"
    Say "  - $InstallDir from your user PATH"
    Say 'Your roots/exclude/commands files in ~\.dc stay where they are.'
    if (-not (Ask 'Remove all of this? [y/N] ')) { Say 'Nothing was changed.'; return }
    if (Test-Path -LiteralPath $helper) { & $helper --uninstall --yes }
    foreach ($p in Get-ProfileFiles) { Remove-ProfileBlock $p }
    Update-UserPath $InstallDir $false
    foreach ($f in 'dc-helper.exe', 'dc-watcher.exe', 'dc.ps1') { Remove-Item -LiteralPath (Join-Path $InstallDir $f) -Force -ErrorAction SilentlyContinue }
    if ((Test-Path -LiteralPath $InstallDir) -and -not (Get-ChildItem -LiteralPath $InstallDir -Force)) { Remove-Item -LiteralPath $InstallDir -Force }
    Say 'dc is removed. Open a new PowerShell window to drop the dc function from running sessions.'
}

# Dot-sourcing (as the tests do) only loads the functions.
if ($MyInvocation.InvocationName -ne '.') {
    if ($Mode -eq 'uninstall') { Uninstall-Dc } else { Install-Dc }
}
