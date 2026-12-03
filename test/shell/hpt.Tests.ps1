# Pester 5 tests for shell/hpt.ps1.   Invoke-Pester test/shell/hpt.Tests.ps1
# Works on Windows PowerShell 5.1 and PowerShell 7+ (needs Pester 5, and Go to build hpt-helper).

Describe 'hpt.ps1' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
        $script:tmp = Join-Path ([IO.Path]::GetTempPath()) ("hpt-pester-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:tmp | Out-Null
        if ($env:OS -ne 'Windows_NT') { $script:tmp = (& realpath $script:tmp) } # macOS: /var is a symlink
        $exe = if ($IsWindows -or $env:OS -eq 'Windows_NT') { 'hpt-helper.exe' } else { 'hpt-helper' }
        if ($env:OS -eq 'Windows_NT') { $env:GOARCH = 'amd64' } # the local Go may be 32-bit
        Push-Location $root
        try { & go build -o (Join-Path $script:tmp $exe) ./cmd/hpt-helper; if ($LASTEXITCODE) { throw 'go build failed' } } finally { Pop-Location }

        $fx = Join-Path $script:tmp 'fx'
        foreach ($d in 'work\alpha', 'work\beta', 'home\projects\gamma', 'other\gamma', 'code', 'plain') {
            New-Item -ItemType Directory -Path (Join-Path $fx $d) -Force | Out-Null
        }
        $env:HPT_HELPER = Join-Path $script:tmp $exe
        $env:HPT_DATA_DIR = Join-Path $script:tmp 'data'
        $env:HPT_CONFIG_DIR = Join-Path $script:tmp 'config'
        $env:HPT_ROOTS = $fx
        New-Item -ItemType Directory -Path $env:HPT_CONFIG_DIR | Out-Null
        & $env:HPT_HELPER scan | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $fx 'plain\later') | Out-Null # created after the scan

        # Stub editors record where they ran and with which arguments.
        $script:log = Join-Path $script:tmp 'runs.log'
        $bin = Join-Path $script:tmp 'bin'
        New-Item -ItemType Directory -Path $bin | Out-Null
        foreach ($c in 'code', 'nano', 'vi', 'claude', 'opencode', 'codex', 'agy', 'extra') {
            if ($env:OS -eq 'Windows_NT') {
                Set-Content -Path (Join-Path $bin "$c.cmd") -Value "@echo off`r`necho $c^|%CD%^|%* >> `"$script:log`""
            } else {
                Set-Content -Path (Join-Path $bin $c) -Value "#!/bin/sh`necho `"$c|`$(pwd)|`$*`" >> `"$script:log`""
                chmod +x (Join-Path $bin $c)
            }
        }
        $env:PATH = $bin + [IO.Path]::PathSeparator + $env:PATH
        $script:fx = (Get-Item $fx).FullName
        $script:source = Join-Path $root 'shell\hpt.ps1'
        . $script:source

        # Runs a command in a fresh PowerShell that believes it is interactive, with these lines typed
        # on its input: hpt-helper asks its questions for real. Returns what was printed and where it ended.
        function Invoke-Typed([string]$Command, [string[]]$Lines = @('')) {
            # hpt asks on stderr; under 'Stop' (as CI runs) Windows PowerShell would take 2>&1 for a failure
            $ErrorActionPreference = 'Continue'
            $code = ". '$script:source'; function Test-HptInteractive { `$true }; Set-Location -LiteralPath '$(Join-Path $script:fx 'plain')'; $Command; 'HERE=' + (Get-Location).ProviderPath"
            $text = (($Lines -join "`n") + "`n") | & (Get-Process -Id $PID).Path -NoProfile -Command $code 2>&1 | Out-String -Width 1000
            return [pscustomobject]@{ Text = $text; Here = [regex]::Match($text, 'HERE=([^\r\n]*)').Groups[1].Value }
        }

        # Runs hpt with errors turned into exceptions, so tests can assert on them.
        function Hpt-Strict { $ErrorActionPreference = 'Stop'; hpt @args }
        function Here { (Get-Location).ProviderPath }
        function Ran { (Get-Content $script:log -Raw).Trim() }
    }

    AfterAll {
        Remove-Item -Recurse -Force $script:tmp -ErrorAction SilentlyContinue
        foreach ($v in 'HPT_HELPER', 'HPT_DATA_DIR', 'HPT_CONFIG_DIR', 'HPT_ROOTS') { Remove-Item "env:$v" -ErrorAction SilentlyContinue }
    }

    BeforeEach {
        Set-Location -LiteralPath (Join-Path $script:fx 'plain')
        Set-Content -Path $script:log -Value '' -NoNewline
        Mock Test-HptInteractive { $false }
    }

    Describe 'target resolution' {
        It 'treats <t> as a path' -ForEach @(
            @{ t = '.' }, @{ t = '..' }, @{ t = '../..' }, @{ t = '~' }, @{ t = '/x' }, @{ t = '\x' },
            @{ t = 'a/b' }, @{ t = 'a\b' }, @{ t = '~/x' }, @{ t = 'C:\x' }) {
            Test-HptPathLike $t | Should -BeTrue
        }
        It 'treats <t> as a name' -ForEach @(@{ t = 'alpha' }, @{ t = 'my-project' }, @{ t = 'code' }) {
            Test-HptPathLike $t | Should -BeFalse
        }
    }

    Describe 'navigation' {
        It 'hpt NAME goes to the single match' { hpt alpha; Here | Should -Be (Join-Path $script:fx 'work\alpha') }
        It 'matching ignores case' { hpt BETA; Here | Should -Be (Join-Path $script:fx 'work\beta') }
        It 'hpt with no arguments goes home' { hpt; Here | Should -Be (Get-Item $HOME).FullName }
        It 'hpt cd ..' { hpt cd ..; Here | Should -Be $script:fx }
        It 'hpt cd ../..' { hpt cd ../..; Here | Should -Be $script:tmp }
        It 'hpt .. is a literal path' { hpt ..; Here | Should -Be $script:fx }
        It 'hpt ../.. is cd ../..' { hpt ../..; Here | Should -Be $script:tmp }
        It 'hpt ~ goes home' { hpt ~; Here | Should -Be (Get-Item $HOME).FullName }
        It 'hpt - goes back like cd -' -Skip:($PSVersionTable.PSVersion -lt [version]'6.2') { hpt ..; hpt -; Here | Should -Be (Join-Path $script:fx 'plain') }
        It 'a path with a slash skips the index' { hpt ./later; Here | Should -Be (Join-Path $script:fx 'plain\later') }
        It 'a bare name is never a relative path' { { Hpt-Strict later } | Should -Throw }
        It 'hpt code with no target is the folder named code' { hpt code; Here | Should -Be (Join-Path $script:fx 'code') }
        It 'unknown name is an error and does not move' { { Hpt-Strict nosuchfolder } | Should -Throw; Here | Should -Be (Join-Path $script:fx 'plain') }
    }

    Describe 'several matches' {
        It 'non-interactive: error, no move' { { Hpt-Strict gamma } | Should -Throw; Here | Should -Be (Join-Path $script:fx 'plain') }
        It 'picker: choosing 2 goes to the second match' {
            (Invoke-Typed 'hpt gamma' '2').Here | Should -Be (Join-Path $script:fx 'home\projects\gamma')
        }
        It 'picker: Enter cancels with no change' {
            (Invoke-Typed 'hpt gamma' '').Here | Should -Be (Join-Path $script:fx 'plain')
        }
        It 'picker: invalid input cancels' {
            (Invoke-Typed 'hpt gamma' '9').Here | Should -Be (Join-Path $script:fx 'plain')
        }
    }

    Describe 'commands' {
        It 'hpt code NAME runs in the target and leaves the shell alone' {
            hpt code alpha
            Ran | Should -Be ("code|" + (Join-Path $script:fx 'work\alpha') + "|.")
            Here | Should -Be (Join-Path $script:fx 'plain')
        }
        It 'hpt nano . / hpt vi . / hpt code . run in the current folder' {
            hpt nano .; (Ran) | Should -Be ("nano|" + (Join-Path $script:fx 'plain') + "|")
            Set-Content $script:log ''
            hpt vi .; (Ran) | Should -Be ("vi|" + (Join-Path $script:fx 'plain') + "|")
            Set-Content $script:log ''
            hpt code .; (Ran) | Should -Be ("code|" + (Join-Path $script:fx 'plain') + "|.")
        }
        It 'hpt <c> NAME starts it inside the target' -ForEach @(@{ c = 'claude' }, @{ c = 'opencode' }, @{ c = 'codex' }, @{ c = 'agy' }) {
            hpt $c alpha
            Ran | Should -Be ("$c|" + (Join-Path $script:fx 'work\alpha') + "|")
        }
        It 'asks after the command when interactive: y goes there' {
            $r = Invoke-Typed 'hpt code alpha' 'y'
            Ran | Should -Match '^code\|'
            $r.Here | Should -Be (Join-Path $script:fx 'work\alpha')
            $r.Text | Should -BeLike '*opened in this shell session as well*'
        }
        It 'asks after the command when interactive: <answer> stays' -ForEach @(@{ answer = 'n' }, @{ answer = '' }, @{ answer = 'no' }) {
            (Invoke-Typed 'hpt code alpha' $answer).Here | Should -Be (Join-Path $script:fx 'plain')
        }
        It 'does not ask when the target is the folder you are already in' {
            (Invoke-Typed 'hpt nano .' 'y').Text | Should -Not -BeLike '*Do you want*'
        }
        It '--cd changes directory without asking' {
            $r = Invoke-Typed 'hpt --cd code alpha'
            $r.Here | Should -Be (Join-Path $script:fx 'work\alpha')
            $r.Text | Should -Not -BeLike '*Do you want*'
        }
        It '--no-cd never changes and never asks' {
            $r = Invoke-Typed 'hpt code alpha --no-cd' 'y'
            $r.Here | Should -Be (Join-Path $script:fx 'plain')
            $r.Text | Should -Not -BeLike '*Do you want*'
        }
        It 'unknown command lists the known commands' {
            { Hpt-Strict frobnicate alpha } | Should -Throw '*Known commands: cd ignore code nano vi claude opencode*'
        }
        It 'the commands file adds and overrides commands' {
            Set-Content (Join-Path $env:HPT_CONFIG_DIR 'commands') "# mine`nextra`nnano=-l"
            try {
                hpt extra alpha; Ran | Should -Be ("extra|" + (Join-Path $script:fx 'work\alpha') + "|.")
                Set-Content $script:log ''
                hpt nano alpha; Ran | Should -Be ("nano|" + (Join-Path $script:fx 'work\alpha') + "|-l")
            } finally { Remove-Item (Join-Path $env:HPT_CONFIG_DIR 'commands') }
        }
    }

    Describe 'resume' {
        It 'continues the last agent used there, not the editor' {
            hpt codex alpha; hpt code alpha
            Set-Content $script:log '' -NoNewline
            hpt resume alpha
            Ran | Should -Be ("codex|" + (Join-Path $script:fx 'work\alpha') + "|resume --last")
        }
        It 'without a record, a script gets an error' {
            { Hpt-Strict resume code } | Should -Throw '*no agent recorded*'
        }
        It 'bare hpt resume picks a recent folder' {
            hpt claude beta
            Set-Content $script:log '' -NoNewline
            (Invoke-Typed 'hpt resume' '1', 'y').Here | Should -Be (Join-Path $script:fx 'work\beta')
            Ran | Should -Be ("claude|" + (Join-Path $script:fx 'work\beta') + "|--continue")
        }
    }

    Describe 'several folders' {
        BeforeAll { $env:SSH_CONNECTION = 'test' } # as over SSH: no real tabs or windows while testing
        AfterAll { Remove-Item env:SSH_CONNECTION -ErrorAction SilentlyContinue }
        It 'hpt claude A B runs in each and leaves the shell alone' {
            hpt claude alpha beta
            @(Get-Content $script:log | ForEach-Object { $_.Trim() } | Where-Object { $_ }) | Should -Be @(
                ("claude|" + (Join-Path $script:fx 'work\alpha') + "|"), ("claude|" + (Join-Path $script:fx 'work\beta') + "|"))
            Here | Should -Be (Join-Path $script:fx 'plain')
        }
        It '--cd with several folders is an error' {
            { Hpt-Strict --cd code alpha beta } | Should -Throw '*--cd*'
        }
    }

    Describe 'remembered folder' {
        It 'y opens it without asking again; -no-default forgets it' {
            $first = Join-Path $script:fx 'other\gamma'
            $second = Join-Path $script:fx 'home\projects\gamma'
            (Invoke-Typed 'hpt code gamma; hpt --cd code gamma' '2', 'y', 'n').Here | Should -Be $second
            (Invoke-Typed 'hpt --cd code gamma -no-default' '1', 'n').Here | Should -Be $first
            (Invoke-Typed 'hpt --cd code gamma --no-default' '2', 'n').Here | Should -Be $second
        }
    }

    Describe 'ignore' {
        It 'hpt ignore NAME... drops the folders and does not move' {
            New-Item -ItemType Directory -Path (Join-Path $script:fx 'junk\inside'), (Join-Path $script:fx 'trash2') -Force | Out-Null
            & $env:HPT_HELPER scan | Out-Null
            hpt ignore JUNK trash2 | Out-Null
            Get-Content (Join-Path $env:HPT_CONFIG_DIR 'exclude') | Should -Be 'JUNK', 'trash2'
            & $env:HPT_HELPER query inside | Should -BeNullOrEmpty
            Here | Should -Be (Join-Path $script:fx 'plain')
        }
    }

    Describe 'update' {
        It 'hpt --update runs the installer in update mode on the hpt-helper folder' -Skip:($env:OS -ne 'Windows_NT') {
            $env:HPT_TEST_OUT = Join-Path $script:tmp 'update.txt'
            Mock Invoke-RestMethod { 'param([switch]$Update) Set-Content $env:HPT_TEST_OUT "$Update|$env:HPT_INSTALL_DIR"' }
            try {
                hpt --update
                Get-Content $env:HPT_TEST_OUT | Should -Be ('True|' + (Split-Path -Parent $env:HPT_HELPER))
                $env:HPT_INSTALL_DIR | Should -BeNullOrEmpty
            } finally { Remove-Item env:HPT_TEST_OUT }
        }
        It 'hpt --update reports a failed download' -Skip:($env:OS -ne 'Windows_NT') {
            Mock Invoke-RestMethod { throw 'offline' }
            { Hpt-Strict --update } | Should -Throw '*update failed*offline*'
        }
    }

    Describe 'Tab completion' {
        It 'completes folder names from the index' {
            $m = (TabExpansion2 'hpt al' 5).CompletionMatches.CompletionText
            $m | Should -Contain 'alpha'
        }
        It 'completes command names in the first position' {
            $m = (TabExpansion2 'hpt na' 5).CompletionMatches.CompletionText
            $m | Should -Contain 'nano'
        }
        It 'lists a name once even if several folders share it' {
            @((TabExpansion2 'hpt gam' 6).CompletionMatches.CompletionText | Where-Object { $_ -eq 'gamma' }).Count | Should -Be 1
        }
    }

    Describe 'inline predictor (PowerShell 7.2+)' -Skip:($PSVersionTable.PSVersion -lt [version]'7.2') {
        It 'compiles and identifies itself' {
            Add-Type -TypeDefinition $script:HptPredictorSource
            ([HptPredictor]::new()).Name | Should -Be 'hpt'
        }
    }
}
