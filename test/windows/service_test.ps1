# Real Task Scheduler test: installs the "hpt-watcher" logon task for the current user, checks that the
# watcher it starts keeps the index current, then removes the task. No admin rights needed.
# It temporarily sets HPT_ROOTS, HPT_DATA_DIR and HPT_CONFIG_DIR in your *user* environment so the task watches a small
# temp folder instead of your home folder; all are removed again in the finally block.
#   pwsh -File test/windows/service_test.ps1
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('hpt-svc-' + [guid]::NewGuid().ToString('N'))
$bin = Join-Path $tmp 'bin'; $proj = Join-Path $tmp 'projects'; $data = Join-Path $tmp 'data'
New-Item -ItemType Directory -Path $bin, (Join-Path $proj 'alpha'), $data | Out-Null
$env:GOARCH = 'amd64'
Push-Location $root
& go build -o (Join-Path $bin 'hpt-helper.exe') ./cmd/hpt-helper
& go build -ldflags '-H=windowsgui' -o (Join-Path $bin 'hpt-watcher.exe') ./cmd/hpt-helper
Pop-Location
$helper = Join-Path $bin 'hpt-helper.exe'

$pass = 0; $fail = 0
function Check([bool]$cond, [string]$m, $detail) { if ($cond) { $script:pass++; Write-Host "  ok   $m" } else { $script:fail++; Write-Host "  FAIL $m"; if ($detail) { Write-Host "       $detail" } } }
function Test-Task { cmd /c 'schtasks /Query /TN hpt-watcher >nul 2>&1'; return ($LASTEXITCODE -eq 0) }

if (Test-Task) { throw 'a hpt-watcher task already exists; remove it first (hpt-helper service remove)' }
$env:HPT_ROOTS = $proj; $env:HPT_DATA_DIR = $data
[Environment]::SetEnvironmentVariable('HPT_ROOTS', $proj, 'User')
[Environment]::SetEnvironmentVariable('HPT_DATA_DIR', $data, 'User')
$env:HPT_CONFIG_DIR = Join-Path $tmp 'config' # hpt ignore writes here, not to the real settings
[Environment]::SetEnvironmentVariable('HPT_CONFIG_DIR', $env:HPT_CONFIG_DIR, 'User')
try {
    & $helper service install
    Check (Test-Task) 'task registered in Task Scheduler' ''
    $xml = (cmd /c 'schtasks /Query /TN hpt-watcher /XML') -join "`n"
    Check ($xml -match 'LogonTrigger') 'task triggers at logon' ''
    Check ($xml -match 'hpt-watcher\.exe') 'task runs the console-less hpt-watcher.exe' ''
    Check ($xml -notmatch 'HighestAvailable') 'task is not set to run elevated' ''

    $deadline = (Get-Date).AddSeconds(15)
    while (-not (& $helper service status | Select-String 'answering: True') -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
    Check ([bool](& $helper service status | Select-String 'answering: True')) 'watcher started by the task answers on the named pipe' (& $helper status | Out-String)

    New-Item -ItemType Directory -Path (Join-Path $proj 'fresh-folder') | Out-Null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $found = $null
    while ($sw.ElapsedMilliseconds -lt 1500 -and -not $found) { $found = & $helper query fresh-folder 2>$null; if (-not $found) { Start-Sleep -Milliseconds 20 } }
    Check ([bool]$found) "new folder found by the service watcher (after $($sw.ElapsedMilliseconds) ms)" ''
    Check ($sw.ElapsedMilliseconds -lt 1000) 'within 1 second' "$($sw.ElapsedMilliseconds) ms"
    $p = Get-Process hpt-watcher -ErrorAction SilentlyContinue | Select-Object -First 1
    Check ($p -and $p.MainWindowHandle -eq 0) 'watcher has no window' ''
    Check (Test-Path (Join-Path $data 'watcher.log')) 'watcher logs to a file' ''

    & $helper ignore alpha
    $deadline = (Get-Date).AddSeconds(15)
    while (-not (& $helper service status | Select-String 'answering: True') -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
    Check ([bool](& $helper service status | Select-String 'answering: True')) 'hpt ignore restarts the service watcher' ''
    Check (-not (& $helper query alpha 2>$null)) 'ignored folder left the index' ''

    # update with the service installed: it must stop the watcher, replace both programs and start it again
    $rel = Join-Path $tmp 'release'
    New-Item -ItemType Directory -Path $rel | Out-Null
    Copy-Item $helper (Join-Path $rel 'hpt-helper_windows_amd64.exe')
    Copy-Item (Join-Path $bin 'hpt-watcher.exe') (Join-Path $rel 'hpt-watcher_windows_amd64.exe')
    Set-Content (Join-Path $rel 'checksums.txt') (Get-ChildItem $rel -Filter *.exe | ForEach-Object { "$((Get-FileHash $_.FullName).Hash.ToLower())  $($_.Name)" })
    Add-Content -LiteralPath $helper -Value 'old' # stands in for an older release
    $env:HPT_BASE_URL = ([Uri]$rel).AbsoluteUri; $env:HPT_INSTALL_DIR = $bin
    $out = & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'install\install.ps1') -Update 2>&1 | Out-String
    Remove-Item env:HPT_BASE_URL, env:HPT_INSTALL_DIR
    Check ($out -match 'Updated to') 'update with the service installed' $out
    $deadline = (Get-Date).AddSeconds(15)
    while (-not (& $helper service status | Select-String 'answering: True') -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
    Check ([bool](& $helper service status | Select-String 'answering: True')) 'watcher is running again after the update' $out
} finally {
    & $helper service remove
    Get-Process hpt-watcher -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$tmp*" } | Stop-Process -Force -ErrorAction SilentlyContinue
    [Environment]::SetEnvironmentVariable('HPT_ROOTS', [NullString]::Value, 'User')
    [Environment]::SetEnvironmentVariable('HPT_DATA_DIR', [NullString]::Value, 'User')
    [Environment]::SetEnvironmentVariable('HPT_CONFIG_DIR', [NullString]::Value, 'User')
}
Check (-not (Test-Task)) 'task removed' ''
Start-Sleep -Milliseconds 500
Check (-not (Get-Process hpt-watcher -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$tmp*" })) 'watcher process gone' ''
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host "`nwindows service: $pass passed, $fail failed"
exit ([int]($fail -gt 0))
