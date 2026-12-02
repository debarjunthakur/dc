# Tests install/install.ps1 against a fake release, with the install dir, profiles and PATH redirected
# into a temp folder. The Task Scheduler task has one fixed name that cannot be redirected, and
# uninstalling deletes it, so this test refuses to run while you have one. Run in 5.1 and in pwsh:
#   powershell -File test/windows/installer_test.ps1
# The Task Scheduler step is covered separately (see the README's verification guide).
$ErrorActionPreference = 'Stop'
cmd /c 'schtasks /Query /TN dc-watcher >nul 2>&1'
if ($LASTEXITCODE -eq 0) { throw 'a dc-watcher task exists and this test would delete it; run it on a machine without dc installed (or after: dc-helper service remove)' }
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('dc-wininst-' + [guid]::NewGuid().ToString('N'))
$rel = Join-Path $tmp 'release'
New-Item -ItemType Directory -Path $rel | Out-Null
$env:GOARCH = 'amd64'
Push-Location $root
& go build -o (Join-Path $rel 'dc-helper_windows_amd64.exe') ./cmd/dc-helper
& go build -ldflags '-H=windowsgui' -o (Join-Path $rel 'dc-watcher_windows_amd64.exe') ./cmd/dc-helper
Pop-Location
$sums = Get-ChildItem $rel -Filter *.exe | ForEach-Object { "$((Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower())  $($_.Name)" }
Set-Content -Path (Join-Path $rel 'checksums.txt') -Value $sums

$realDataExisted = Test-Path (Join-Path $env:LOCALAPPDATA 'dc')
$pass = 0; $fail = 0
function Ok([string]$m) { $script:pass++; Write-Host "  ok   $m" }
function Bad([string]$m, $d) { $script:fail++; Write-Host "  FAIL $m"; if ($d) { Write-Host "       $d" } }
function Check([bool]$cond, [string]$m, $detail) { if ($cond) { Ok $m } else { Bad $m $detail } }

function New-Sandbox {
    $s = Join-Path $tmp ([guid]::NewGuid().ToString('N').Substring(0, 6))
    New-Item -ItemType Directory -Path $s | Out-Null
    $env:DC_BASE_URL = ([Uri]$rel).AbsoluteUri
    $env:DC_INSTALL_DIR = Join-Path $s 'dc'
    $env:DC_DATA_DIR = Join-Path $s 'dc'
    $env:DC_CONFIG_DIR = Join-Path $s 'config'
    $env:DC_ROOTS = Join-Path $s 'projects'
    New-Item -ItemType Directory -Path (Join-Path $s 'projects\alpha') -Force | Out-Null
    $env:DC_PROFILES = (Join-Path $s 'p5\profile.ps1') + ';' + (Join-Path $s 'p7\profile.ps1')
    $env:DC_SKIP_PATH = '1'
    return $s
}
function Test-Task { cmd /c 'schtasks /Query /TN dc-watcher >nul 2>&1'; return ($LASTEXITCODE -eq 0) }
function Installer {
    param([string[]]$Flags)
    $exe = (Get-Process -Id $PID).Path # the same PowerShell that runs this test
    $script = Join-Path $root 'install\install.ps1'
    $all = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script) + $Flags
    $ErrorActionPreference = 'Continue'
    & $exe $all 2>&1 | Out-String
}
function Blocks([string]$s) { ([regex]::Matches([IO.File]::ReadAllText((Join-Path $s 'p5\profile.ps1')), '>>> dc \(directory commander\)')).Count }

Write-Host '== installer: auto =='
$s = New-Sandbox
$out = Installer @('-Auto', '-Yes', '-NoService')
Check (Test-Path "$($env:DC_INSTALL_DIR)\dc-helper.exe") 'dc-helper.exe installed' $out
Check (Test-Path "$($env:DC_INSTALL_DIR)\dc-watcher.exe") 'dc-watcher.exe (no console window) installed' $out
Check ($out -match 'checksum ok') 'checksum verified' $out
Check ((Blocks $s) -eq 1) 'profile block added once (PowerShell 5.1 profile)' $out
Check ((Get-Content -Raw (Join-Path $s 'p7\profile.ps1')) -match '>>> dc') 'profile block added to the PowerShell 7 profile' $out
Check (Test-Path "$($env:DC_INSTALL_DIR)\dc.ps1") 'dc.ps1 written' $out
Check ($out -match 'Folders indexed') 'lists what will happen' $out
$null = Installer @('-Auto', '-Yes', '-NoService')
Check ((Blocks $s) -eq 1) 're-run does not duplicate profile lines' ''
$q = & "$($env:DC_INSTALL_DIR)\dc-helper.exe" query alpha
Check ($q -like '*projects\alpha') 'first scan indexed the roots' $q
Check (-not (Test-Task)) 'auto -NoService creates no task' ''
$env:DC_HELPER = "$($env:DC_INSTALL_DIR)\dc-helper.exe"
$ps7 = & pwsh -NoProfile -Command ". '$($env:DC_INSTALL_DIR)\dc.ps1'; dc alpha; (Get-Location).Path"
Check ($ps7 -like '*projects\alpha') 'the installed function works in a fresh pwsh' $ps7

Write-Host '== installer: update =='
$helper = "$($env:DC_INSTALL_DIR)\dc-helper.exe"
$released = (Get-FileHash (Join-Path $rel 'dc-helper_windows_amd64.exe')).Hash
$out = Installer @('-Update')
Check ($out -match 'already up to date') '-Update with the latest release changes nothing' $out
Add-Content -LiteralPath $helper -Value 'old' # stands in for an older release: still runs, different checksum
Set-Content -LiteralPath "$($env:DC_INSTALL_DIR)\dc.ps1" -Value 'stale'
$out = Installer @('-Update')
Check ($out -match 'Updated to') '-Update replaces an older version without questions' $out
Check ((Get-FileHash $helper).Hash -eq $released) 'binary is the released one' $out
Check ((Get-Content -Raw "$($env:DC_INSTALL_DIR)\dc.ps1") -match 'function dc') 'shell function rewritten' ''
Check ((Blocks $s) -eq 1) 'profile left alone' ''
Check (-not (Test-Task)) 'update adds no task' ''

Write-Host '== installer: uninstall =='
$out = Installer @('-Uninstall', '-Yes')
Check (-not (Test-Path "$($env:DC_INSTALL_DIR)\dc-helper.exe")) 'binary removed' $out
Check ((Blocks $s) -eq 0) 'profile lines removed' $out
Check (-not (Test-Path $env:DC_INSTALL_DIR)) 'install folder gone' (Get-ChildItem $env:DC_INSTALL_DIR -ErrorAction SilentlyContinue | Out-String)
Check (-not (Test-Task)) 'no scheduled task left' ''

Write-Host '== installer: manual =='
$s = New-Sandbox
$out = Installer @('-Manual', '-Yes')
Check ($out -match 'Run this step\?' -or $out -match 'Manual mode') 'manual mode explains each step' $out
Check ($out -match 'dc-helper scan') 'tells the user to run dc-helper scan' $out
Check (-not (Test-Task)) 'manual mode created no task' ''
$null = Installer @('-Uninstall', '-Yes')

Write-Host '== installer: safety =='
$s = New-Sandbox
$bad = Join-Path $rel 'checksums.txt'
$good = Get-Content $bad
Set-Content $bad ($good | ForEach-Object { '0' + $_.Substring(1) })
$out = Installer @('-Auto', '-Yes', '-NoService')
Check ($out -match 'checksum mismatch') 'aborts on checksum mismatch' $out
Check (-not (Test-Path "$($env:DC_INSTALL_DIR)\dc-helper.exe")) 'nothing installed after mismatch' ''
Set-Content $bad $good
$out = Installer @()
Check ($out -match 'no terminal') 'refuses without a terminal or -Yes' $out
Check (-not (Test-Path "$($env:DC_INSTALL_DIR)\dc-helper.exe")) 'non-interactive run changed nothing' ''

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
# The scheduled task runs with your real environment, so it may have written to the real data folder.
if (-not $realDataExisted) { Remove-Item -Recurse -Force (Join-Path $env:LOCALAPPDATA 'dc') -ErrorAction SilentlyContinue }
Write-Host ''
Write-Host "windows installer: $pass passed, $fail failed"
exit ([int]($fail -gt 0))
