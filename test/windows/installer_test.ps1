# Tests install/install.ps1 against a fake release, with the install dir, profiles and PATH redirected
# into a temp folder. The Task Scheduler task has one fixed name that cannot be redirected, and
# uninstalling deletes it, so this test refuses to run while you have one. Run in 5.1 and in pwsh:
#   powershell -File test/windows/installer_test.ps1
# The Task Scheduler step is covered separately (see the README's verification guide).
$ErrorActionPreference = 'Stop'
cmd /c 'schtasks /Query /TN hpt-watcher >nul 2>&1'
if ($LASTEXITCODE -eq 0) { throw 'a hpt-watcher task exists and this test would delete it; run it on a machine without hpt installed (or after: hpt-helper service remove)' }
cmd /c 'schtasks /Query /TN dc-watcher >nul 2>&1'
if ($LASTEXITCODE -eq 0) { throw 'a dc-watcher task exists and this test would delete it (the installer removes an old dc install); run it on a machine without dc' }
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('hpt-wininst-' + [guid]::NewGuid().ToString('N'))
$rel = Join-Path $tmp 'release'
New-Item -ItemType Directory -Path $rel | Out-Null
$env:GOARCH = 'amd64'
Push-Location $root
& go build -o (Join-Path $rel 'hpt-helper_windows_amd64.exe') ./cmd/hpt-helper
& go build -ldflags '-H=windowsgui' -o (Join-Path $rel 'hpt-watcher_windows_amd64.exe') ./cmd/hpt-helper
Pop-Location
$sums = Get-ChildItem $rel -Filter *.exe | ForEach-Object { "$((Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower())  $($_.Name)" }
Set-Content -Path (Join-Path $rel 'checksums.txt') -Value $sums

$realDataExisted = Test-Path (Join-Path $env:LOCALAPPDATA 'hpt')
$pass = 0; $fail = 0
function Ok([string]$m) { $script:pass++; Write-Host "  ok   $m" }
function Bad([string]$m, $d) { $script:fail++; Write-Host "  FAIL $m"; if ($d) { Write-Host "       $d" } }
function Check([bool]$cond, [string]$m, $detail) { if ($cond) { Ok $m } else { Bad $m $detail } }

function New-Sandbox {
    $s = Join-Path $tmp ([guid]::NewGuid().ToString('N').Substring(0, 6))
    New-Item -ItemType Directory -Path $s | Out-Null
    $env:HPT_BASE_URL = ([Uri]$rel).AbsoluteUri
    $env:HPT_INSTALL_DIR = Join-Path $s 'hpt'
    $env:HPT_DATA_DIR = Join-Path $s 'hpt'
    $env:HPT_CONFIG_DIR = Join-Path $s 'config'
    $env:HPT_ROOTS = Join-Path $s 'projects'
    New-Item -ItemType Directory -Path (Join-Path $s 'projects\alpha') -Force | Out-Null
    $env:HPT_PROFILES = (Join-Path $s 'p5\profile.ps1') + ';' + (Join-Path $s 'p7\profile.ps1')
    $env:HPT_SKIP_PATH = '1'
    # Git Bash's start-up files: a sandbox, never your real ~/.bashrc
    $env:HPT_BASH_HOME = Join-Path $s 'home'
    New-Item -ItemType Directory $env:HPT_BASH_HOME | Out-Null
    # where an old dc install would be: always inside the sandbox, never your real one
    $env:DC_INSTALL_DIR = Join-Path $s 'olddc'
    $env:DC_CONFIG_DIR = Join-Path $s 'oldconfig'
    return $s
}
function Test-Task { cmd /c 'schtasks /Query /TN hpt-watcher >nul 2>&1'; return ($LASTEXITCODE -eq 0) }
function Installer {
    param([string[]]$Flags)
    $exe = (Get-Process -Id $PID).Path # the same PowerShell that runs this test
    $script = Join-Path $root 'install\install.ps1'
    $all = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script) + $Flags
    $ErrorActionPreference = 'Continue'
    & $exe $all 2>&1 | Out-String
}
function Blocks([string]$s) { ([regex]::Matches([IO.File]::ReadAllText((Join-Path $s 'p5\profile.ps1')), '>>> hpt >>>')).Count }

Write-Host '== installer: auto =='
$s = New-Sandbox
$out = Installer @('-Auto', '-Yes', '-NoService')
Check (Test-Path "$($env:HPT_INSTALL_DIR)\hpt-helper.exe") 'hpt-helper.exe installed' $out
Check (Test-Path "$($env:HPT_INSTALL_DIR)\hpt-watcher.exe") 'hpt-watcher.exe (no console window) installed' $out
Check ($out -match 'checksum ok') 'checksum verified' $out
Check ((Blocks $s) -eq 1) 'profile block added once (PowerShell 5.1 profile)' $out
Check ((Get-Content -Raw (Join-Path $s 'p7\profile.ps1')) -match '>>> hpt') 'profile block added to the PowerShell 7 profile' $out
Check (Test-Path "$($env:HPT_INSTALL_DIR)\hpt.ps1") 'hpt.ps1 written' $out
Check ($out -match 'Folders indexed') 'lists what will happen' $out
$null = Installer @('-Auto', '-Yes', '-NoService')
Check ((Blocks $s) -eq 1) 're-run does not duplicate profile lines' ''
$q = & "$($env:HPT_INSTALL_DIR)\hpt-helper.exe" query alpha
Check ($q -like '*projects\alpha') 'first scan indexed the roots' $q
Check (-not (Test-Task)) 'auto -NoService creates no task' ''
$env:HPT_HELPER = "$($env:HPT_INSTALL_DIR)\hpt-helper.exe"
$ps7 = & pwsh -NoProfile -Command ". '$($env:HPT_INSTALL_DIR)\hpt.ps1'; hpt alpha; (Get-Location).Path"
Check ($ps7 -like '*projects\alpha') 'the installed function works in a fresh pwsh' $ps7

Write-Host '== installer: Git Bash =='
$gitBash = $null
$git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
for ($d = if ($git) { Split-Path $git.Source }; $d; $d = Split-Path $d) {
    if (Test-Path (Join-Path $d 'git-bash.exe')) { $gitBash = Join-Path $d 'bin\bash.exe'; break }
}
if ($gitBash) {
    $rc = Join-Path $env:HPT_BASH_HOME '.bashrc'
    Check ($out -match 'Shells found: .*Git Bash' -and $out -match [regex]::Escape($rc)) 'says it found Git Bash and what it changes' $out
    Check (([regex]::Matches((Get-Content -Raw $rc), '>>> hpt >>>')).Count -eq 1) 'one block in .bashrc' (Get-Content -Raw $rc)
    Check (Test-Path "$($env:HPT_INSTALL_DIR)\hpt.sh") 'hpt.sh written' ''
    Check (-not (Get-Content -Raw $rc).Contains("`r")) '.bashrc block has Unix line endings' ''
    $env:HPT_HELPER = "$($env:HPT_INSTALL_DIR)\hpt-helper.exe"
    $got = & $gitBash --norc --noprofile -c ". '$($rc -replace '\\', '/')'; hpt alpha; pwd -W" | Select-Object -Last 1
    Check ($got -like '*projects/alpha') 'the installed function works in Git Bash' $got
    Remove-Item env:HPT_HELPER
} else { Write-Host '  skipped: Git Bash not installed' }

Write-Host '== installer: update =='
$helper = "$($env:HPT_INSTALL_DIR)\hpt-helper.exe"
$released = (Get-FileHash (Join-Path $rel 'hpt-helper_windows_amd64.exe')).Hash
$out = Installer @('-Update')
Check ($out -match 'already up to date') '-Update with the latest release changes nothing' $out
Add-Content -LiteralPath $helper -Value 'old' # stands in for an older release: still runs, different checksum
Set-Content -LiteralPath "$($env:HPT_INSTALL_DIR)\hpt.ps1" -Value 'stale'
if ($gitBash) { Set-Content -LiteralPath "$($env:HPT_INSTALL_DIR)\hpt.sh" -Value 'stale' }
$out = Installer @('-Update')
Check ($out -match 'Updated to') '-Update replaces an older version without questions' $out
Check ((Get-FileHash $helper).Hash -eq $released) 'binary is the released one' $out
Check ((Get-Content -Raw "$($env:HPT_INSTALL_DIR)\hpt.ps1") -match 'function hpt') 'shell function rewritten' ''
Check ((Blocks $s) -eq 1) 'profile left alone' ''
if ($gitBash) { Check ((Get-Content -Raw "$($env:HPT_INSTALL_DIR)\hpt.sh") -match '(?m)^hpt\(\)') 'Git Bash function rewritten' '' }
Check (-not (Test-Task)) 'update adds no task' ''

Write-Host '== installer: uninstall =='
$out = Installer @('-Uninstall', '-Yes')
Check (-not (Test-Path "$($env:HPT_INSTALL_DIR)\hpt-helper.exe")) 'binary removed' $out
Check ((Blocks $s) -eq 0) 'profile lines removed' $out
if ($gitBash) { Check (-not [IO.File]::ReadAllText((Join-Path $env:HPT_BASH_HOME '.bashrc')).Contains('>>> hpt')) 'Git Bash lines removed' $out }
Check (-not (Test-Path $env:HPT_INSTALL_DIR)) 'install folder gone' (Get-ChildItem $env:HPT_INSTALL_DIR -ErrorAction SilentlyContinue | Out-String)
Check (-not (Test-Task)) 'no scheduled task left' ''

Write-Host '== installer: manual =='
$s = New-Sandbox
$out = Installer @('-Manual', '-Yes')
Check ($out -match 'Run this step\?' -or $out -match 'Manual mode') 'manual mode explains each step' $out
Check ($out -match 'hpt-helper scan') 'tells the user to run hpt-helper scan' $out
Check (-not (Test-Task)) 'manual mode created no task' ''
$null = Installer @('-Uninstall', '-Yes')

Write-Host '== installer: old dc install =='
# stands in for the old dc-helper.exe: records how it was called, next to its folder
$stub = Join-Path $tmp 'stub'
New-Item -ItemType Directory $stub | Out-Null
Set-Content (Join-Path $stub 'main.go') @'
package main

import (
	"os"
	"path/filepath"
	"strings"
)

func main() {
	exe, _ := os.Executable()
	os.WriteFile(filepath.Join(filepath.Dir(exe), "..", "old-calls"), []byte(strings.Join(os.Args[1:], " ")), 0o644)
}
'@
& go build -o (Join-Path $stub 'dc-helper.exe') (Join-Path $stub 'main.go')
$s = New-Sandbox
New-Item -ItemType Directory $env:DC_INSTALL_DIR, $env:DC_CONFIG_DIR, $env:HPT_CONFIG_DIR, (Join-Path $s 'p5') | Out-Null
Copy-Item (Join-Path $stub 'dc-helper.exe') $env:DC_INSTALL_DIR
Set-Content (Join-Path $env:DC_INSTALL_DIR 'dc.ps1') 'old'
Set-Content (Join-Path $env:DC_CONFIG_DIR 'exclude') 'old-exclude'
Set-Content (Join-Path $env:DC_CONFIG_DIR 'commands') 'nano=-l'
Set-Content (Join-Path $env:HPT_CONFIG_DIR 'commands') 'mine'
Set-Content (Join-Path $s 'p5\profile.ps1') "keep me`r`n# >>> dc (directory commander) >>>`r`n. old.ps1`r`n# <<< dc <<<`r`nand me"
$out = Installer @('-Auto', '-Yes', '-NoService')
Check ($out -match 'Found an old dc install') 'lists the old install' $out
Check ((Get-Content (Join-Path $s 'old-calls') -ErrorAction SilentlyContinue) -eq '--uninstall --yes') 'old helper removes its own task and cache' $out
Check (-not (Test-Path $env:DC_INSTALL_DIR)) 'old binaries and folder removed' $out
$profileText = Get-Content -Raw (Join-Path $s 'p5\profile.ps1')
Check ($profileText -notmatch 'directory commander' -and $profileText -match 'keep me' -and $profileText -match 'and me' -and (Blocks $s) -eq 1) 'old block replaced, other lines kept' $profileText
Check ((Get-Content (Join-Path $env:HPT_CONFIG_DIR 'exclude') -ErrorAction SilentlyContinue) -eq 'old-exclude') 'settings copied' $out
Check ((Get-Content (Join-Path $env:HPT_CONFIG_DIR 'commands')) -eq 'mine') 'existing settings not overwritten' ''
Check (Test-Path (Join-Path $env:DC_CONFIG_DIR 'exclude')) 'old settings kept' ''
$null = Installer @('-Uninstall', '-Yes')
$s = New-Sandbox
$out = Installer @('-Auto', '-Yes', '-NoService')
Check ($out -notmatch 'old dc') 'no old dc, nothing about it' $out
$null = Installer @('-Uninstall', '-Yes')
$s = New-Sandbox
New-Item -ItemType Directory $env:DC_INSTALL_DIR | Out-Null
Copy-Item (Join-Path $stub 'dc-helper.exe') $env:DC_INSTALL_DIR
$out = Installer @('-Update')
Check ($out -match 'renamed to hpt') '-Update on an old dc install says to run the installer' $out

Write-Host '== installer: started from PowerShell 7 through another program =='
# Windows PowerShell then inherits 7's module path (hpt --update from Git Bash does this)
$seven = Get-Command pwsh -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($seven) {
    $s = New-Sandbox
    $saved = $env:PSModulePath
    $env:PSModulePath = (& $seven.Source -NoProfile -Command '$PSHOME') + '\Modules;' + $saved
    $ErrorActionPreference = 'Continue'
    $out = cmd /c "powershell -NoProfile -ExecutionPolicy Bypass -File `"$root\install\install.ps1`" -Auto -Yes -NoService 2>&1" | Out-String
    $ErrorActionPreference = 'Stop'
    $env:PSModulePath = $saved
    Check (Test-Path "$($env:HPT_INSTALL_DIR)\hpt-helper.exe") 'Windows PowerShell still installs' $out
    $null = Installer @('-Uninstall', '-Yes')
} else { Write-Host '  skipped: PowerShell 7 not installed' }

Write-Host '== installer: safety =='
$s = New-Sandbox
$bad = Join-Path $rel 'checksums.txt'
$good = Get-Content $bad
Set-Content $bad ($good | ForEach-Object { '00000000' + $_.Substring(8) })
$out = Installer @('-Auto', '-Yes', '-NoService')
Check ($out -match 'checksum mismatch') 'aborts on checksum mismatch' $out
Check (-not (Test-Path "$($env:HPT_INSTALL_DIR)\hpt-helper.exe")) 'nothing installed after mismatch' ''
Set-Content $bad $good
$out = Installer @()
Check ($out -match 'no terminal') 'refuses without a terminal or -Yes' $out
Check (-not (Test-Path "$($env:HPT_INSTALL_DIR)\hpt-helper.exe")) 'non-interactive run changed nothing' ''

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
# The scheduled task runs with your real environment, so it may have written to the real data folder.
if (-not $realDataExisted) { Remove-Item -Recurse -Force (Join-Path $env:LOCALAPPDATA 'hpt') -ErrorAction SilentlyContinue }
Write-Host ''
Write-Host "windows installer: $pass passed, $fail failed"
exit ([int]($fail -gt 0))
