# Real Task Scheduler test: installs the "dc-watcher" logon task for the current user, checks that the
# watcher it starts keeps the index current, then removes the task. No admin rights needed.
# It temporarily sets DC_ROOTS, DC_DATA_DIR and DC_CONFIG_DIR in your *user* environment so the task watches a small
# temp folder instead of your home folder; all are removed again in the finally block.
#   pwsh -File test/windows/service_test.ps1
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('dc-svc-' + [guid]::NewGuid().ToString('N'))
$bin = Join-Path $tmp 'bin'; $proj = Join-Path $tmp 'projects'; $data = Join-Path $tmp 'data'
New-Item -ItemType Directory -Path $bin, (Join-Path $proj 'alpha'), $data | Out-Null
$env:GOARCH = 'amd64'
Push-Location $root
& go build -o (Join-Path $bin 'dc-helper.exe') ./cmd/dc-helper
& go build -ldflags '-H=windowsgui' -o (Join-Path $bin 'dc-watcher.exe') ./cmd/dc-helper
Pop-Location
$helper = Join-Path $bin 'dc-helper.exe'

$pass = 0; $fail = 0
function Check([bool]$cond, [string]$m, $detail) { if ($cond) { $script:pass++; Write-Host "  ok   $m" } else { $script:fail++; Write-Host "  FAIL $m"; if ($detail) { Write-Host "       $detail" } } }
function Test-Task { cmd /c 'schtasks /Query /TN dc-watcher >nul 2>&1'; return ($LASTEXITCODE -eq 0) }

if (Test-Task) { throw 'a dc-watcher task already exists; remove it first (dc-helper service remove)' }
$env:DC_ROOTS = $proj; $env:DC_DATA_DIR = $data
[Environment]::SetEnvironmentVariable('DC_ROOTS', $proj, 'User')
[Environment]::SetEnvironmentVariable('DC_DATA_DIR', $data, 'User')
$env:DC_CONFIG_DIR = Join-Path $tmp 'config' # dc ignore writes here, not to the real settings
[Environment]::SetEnvironmentVariable('DC_CONFIG_DIR', $env:DC_CONFIG_DIR, 'User')
try {
    & $helper service install
    Check (Test-Task) 'task registered in Task Scheduler' ''
    $xml = (cmd /c 'schtasks /Query /TN dc-watcher /XML') -join "`n"
    Check ($xml -match 'LogonTrigger') 'task triggers at logon' ''
    Check ($xml -match 'dc-watcher\.exe') 'task runs the console-less dc-watcher.exe' ''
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
    $p = Get-Process dc-watcher -ErrorAction SilentlyContinue | Select-Object -First 1
    Check ($p -and $p.MainWindowHandle -eq 0) 'watcher has no window' ''
    Check (Test-Path (Join-Path $data 'watcher.log')) 'watcher logs to a file' ''

    & $helper ignore alpha
    $deadline = (Get-Date).AddSeconds(15)
    while (-not (& $helper service status | Select-String 'answering: True') -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
    Check ([bool](& $helper service status | Select-String 'answering: True')) 'dc ignore restarts the service watcher' ''
    Check (-not (& $helper query alpha 2>$null)) 'ignored folder left the index' ''
} finally {
    & $helper service remove
    Get-Process dc-watcher -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$tmp*" } | Stop-Process -Force -ErrorAction SilentlyContinue
    [Environment]::SetEnvironmentVariable('DC_ROOTS', $null, 'User')
    [Environment]::SetEnvironmentVariable('DC_DATA_DIR', $null, 'User')
    [Environment]::SetEnvironmentVariable('DC_CONFIG_DIR', $null, 'User')
}
Check (-not (Test-Task)) 'task removed' ''
Start-Sleep -Milliseconds 500
Check (-not (Get-Process dc-watcher -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$tmp*" })) 'watcher process gone' ''
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host "`nwindows service: $pass passed, $fail failed"
exit ([int]($fail -gt 0))
