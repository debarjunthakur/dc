# Pester 5 tests for shell/dc.ps1.   Invoke-Pester test/shell/dc.Tests.ps1
# Works on Windows PowerShell 5.1 and PowerShell 7+ (needs Pester 5, and Go to build dc-helper).

Describe 'dc.ps1' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
        $script:tmp = Join-Path ([IO.Path]::GetTempPath()) ("dc-pester-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:tmp | Out-Null
        $exe = if ($IsWindows -or $env:OS -eq 'Windows_NT') { 'dc-helper.exe' } else { 'dc-helper' }
        $env:GOARCH = 'amd64'
        Push-Location $root
        try { & go build -o (Join-Path $script:tmp $exe) ./cmd/dc-helper; if ($LASTEXITCODE) { throw 'go build failed' } } finally { Pop-Location }

        $fx = Join-Path $script:tmp 'fx'
        foreach ($d in 'work\alpha', 'work\beta', 'home\projects\gamma', 'other\gamma', 'code', 'plain') {
            New-Item -ItemType Directory -Path (Join-Path $fx $d) -Force | Out-Null
        }
        $env:DC_HELPER = Join-Path $script:tmp $exe
        $env:DC_DATA_DIR = Join-Path $script:tmp 'data'
        $env:DC_CONFIG_DIR = Join-Path $script:tmp 'config'
        $env:DC_ROOTS = $fx
        New-Item -ItemType Directory -Path $env:DC_CONFIG_DIR | Out-Null
        & $env:DC_HELPER scan | Out-Null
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
        . (Join-Path $root 'shell\dc.ps1')

        # Runs dc with errors turned into exceptions, so tests can assert on them.
        function Dc-Strict { $ErrorActionPreference = 'Stop'; dc @args }
        function Here { (Get-Location).ProviderPath }
        function Ran { (Get-Content $script:log -Raw).Trim() }
    }

    AfterAll {
        Remove-Item -Recurse -Force $script:tmp -ErrorAction SilentlyContinue
        foreach ($v in 'DC_HELPER', 'DC_DATA_DIR', 'DC_CONFIG_DIR', 'DC_ROOTS') { Remove-Item "env:$v" -ErrorAction SilentlyContinue }
    }

    BeforeEach {
        Set-Location -LiteralPath (Join-Path $script:fx 'plain')
        Set-Content -Path $script:log -Value '' -NoNewline
        Mock Test-DcInteractive { $false }
        Mock Read-DcAnswer { throw 'must not ask' }
    }

    Describe 'target resolution' {
        It 'treats <t> as a path' -ForEach @(
            @{ t = '.' }, @{ t = '..' }, @{ t = '../..' }, @{ t = '~' }, @{ t = '/x' }, @{ t = '\x' },
            @{ t = 'a/b' }, @{ t = 'a\b' }, @{ t = '~/x' }, @{ t = 'C:\x' }) {
            Test-DcPathLike $t | Should -BeTrue
        }
        It 'treats <t> as a name' -ForEach @(@{ t = 'alpha' }, @{ t = 'my-project' }, @{ t = 'code' }) {
            Test-DcPathLike $t | Should -BeFalse
        }
    }

    Describe 'navigation' {
        It 'dc NAME goes to the single match' { dc alpha; Here | Should -Be (Join-Path $script:fx 'work\alpha') }
        It 'matching ignores case' { dc BETA; Here | Should -Be (Join-Path $script:fx 'work\beta') }
        It 'dc with no arguments goes home' { dc; Here | Should -Be (Get-Item $HOME).FullName }
        It 'dc cd ..' { dc cd ..; Here | Should -Be $script:fx }
        It 'dc cd ../..' { dc cd ../..; Here | Should -Be $script:tmp }
        It 'dc .. is a literal path' { dc ..; Here | Should -Be $script:fx }
        It 'dc ../.. is cd ../..' { dc ../..; Here | Should -Be $script:tmp }
        It 'dc ~ goes home' { dc ~; Here | Should -Be (Get-Item $HOME).FullName }
        It 'dc - goes back like cd -' -Skip:($PSVersionTable.PSVersion -lt [version]'6.2') { dc ..; dc -; Here | Should -Be (Join-Path $script:fx 'plain') }
        It 'a path with a slash skips the index' { dc ./later; Here | Should -Be (Join-Path $script:fx 'plain\later') }
        It 'a bare name is never a relative path' { { Dc-Strict later } | Should -Throw }
        It 'dc code with no target is the folder named code' { dc code; Here | Should -Be (Join-Path $script:fx 'code') }
        It 'unknown name is an error and does not move' { { Dc-Strict nosuchfolder } | Should -Throw; Here | Should -Be (Join-Path $script:fx 'plain') }
    }

    Describe 'several matches' {
        It 'non-interactive: error, no move' { { Dc-Strict gamma } | Should -Throw; Here | Should -Be (Join-Path $script:fx 'plain') }
        It 'picker: choosing 2 goes to the second match' {
            Mock Test-DcInteractive { $true }
            Mock Read-DcAnswer { '2' }
            dc gamma
            Here | Should -Be (Join-Path $script:fx 'home\projects\gamma')
        }
        It 'picker: Enter cancels with no change' {
            Mock Test-DcInteractive { $true }
            Mock Read-DcAnswer { '' }
            dc gamma
            Here | Should -Be (Join-Path $script:fx 'plain')
        }
        It 'picker: invalid input cancels' {
            Mock Test-DcInteractive { $true }
            Mock Read-DcAnswer { '9' }
            dc gamma
            Here | Should -Be (Join-Path $script:fx 'plain')
        }
    }

    Describe 'commands' {
        It 'dc code NAME runs in the target and leaves the shell alone' {
            dc code alpha
            Ran | Should -Be ("code|" + (Join-Path $script:fx 'work\alpha') + "|.")
            Here | Should -Be (Join-Path $script:fx 'plain')
            Should -Invoke Read-DcAnswer -Times 0
        }
        It 'dc nano . / dc vi . / dc code . run in the current folder' {
            dc nano .; (Ran) | Should -Be ("nano|" + (Join-Path $script:fx 'plain') + "|")
            Set-Content $script:log ''
            dc vi .; (Ran) | Should -Be ("vi|" + (Join-Path $script:fx 'plain') + "|")
            Set-Content $script:log ''
            dc code .; (Ran) | Should -Be ("code|" + (Join-Path $script:fx 'plain') + "|.")
        }
        It 'dc <c> NAME starts it inside the target' -ForEach @(@{ c = 'claude' }, @{ c = 'opencode' }, @{ c = 'codex' }, @{ c = 'agy' }) {
            dc $c alpha
            Ran | Should -Be ("$c|" + (Join-Path $script:fx 'work\alpha') + "|")
        }
        It 'asks after the command when interactive: y goes there' {
            Mock Test-DcInteractive { $true }
            Mock Read-DcAnswer { 'y' }
            dc code alpha
            Ran | Should -Match '^code\|'
            Here | Should -Be (Join-Path $script:fx 'work\alpha')
            Should -Invoke Read-DcAnswer -Times 1 -ParameterFilter { $Prompt -like '*opened in this shell session as well*' }
        }
        It 'asks after the command when interactive: <answer> stays' -ForEach @(@{ answer = 'n' }, @{ answer = '' }, @{ answer = 'no' }) {
            Mock Test-DcInteractive { $true }
            Mock Read-DcAnswer { $answer }.GetNewClosure()
            dc code alpha
            Here | Should -Be (Join-Path $script:fx 'plain')
        }
        It 'does not ask when the target is the folder you are already in' {
            Mock Test-DcInteractive { $true }
            dc nano .
            Should -Invoke Read-DcAnswer -Times 0
        }
        It '--cd changes directory without asking' {
            Mock Test-DcInteractive { $true }
            dc --cd code alpha
            Here | Should -Be (Join-Path $script:fx 'work\alpha')
            Should -Invoke Read-DcAnswer -Times 0
        }
        It '--no-cd never changes and never asks' {
            Mock Test-DcInteractive { $true }
            dc code alpha --no-cd
            Here | Should -Be (Join-Path $script:fx 'plain')
            Should -Invoke Read-DcAnswer -Times 0
        }
        It 'unknown command lists the known commands' {
            { Dc-Strict frobnicate alpha } | Should -Throw '*Known commands: cd ignore code nano vi claude opencode*'
        }
        It 'the commands file adds and overrides commands' {
            Set-Content (Join-Path $env:DC_CONFIG_DIR 'commands') "# mine`nextra`nnano=-l"
            try {
                dc extra alpha; Ran | Should -Be ("extra|" + (Join-Path $script:fx 'work\alpha') + "|.")
                Set-Content $script:log ''
                dc nano alpha; Ran | Should -Be ("nano|" + (Join-Path $script:fx 'work\alpha') + "|-l")
            } finally { Remove-Item (Join-Path $env:DC_CONFIG_DIR 'commands') }
        }
    }

    Describe 'ignore' {
        It 'dc ignore NAME... drops the folders and does not move' {
            New-Item -ItemType Directory -Path (Join-Path $script:fx 'junk\inside'), (Join-Path $script:fx 'trash2') -Force | Out-Null
            & $env:DC_HELPER scan | Out-Null
            dc ignore JUNK trash2 | Out-Null
            Get-Content (Join-Path $env:DC_CONFIG_DIR 'exclude') | Should -Be 'JUNK', 'trash2'
            & $env:DC_HELPER query inside | Should -BeNullOrEmpty
            Here | Should -Be (Join-Path $script:fx 'plain')
        }
    }

    Describe 'update' {
        It 'dc --update runs the installer in update mode on the dc-helper folder' {
            $env:DC_TEST_OUT = Join-Path $script:tmp 'update.txt'
            Mock Invoke-RestMethod { 'param([switch]$Update) Set-Content $env:DC_TEST_OUT "$Update|$env:DC_INSTALL_DIR"' }
            try {
                dc --update
                Get-Content $env:DC_TEST_OUT | Should -Be ('True|' + (Split-Path -Parent $env:DC_HELPER))
                $env:DC_INSTALL_DIR | Should -BeNullOrEmpty
            } finally { Remove-Item env:DC_TEST_OUT }
        }
        It 'dc --update reports a failed download' {
            Mock Invoke-RestMethod { throw 'offline' }
            { Dc-Strict --update } | Should -Throw '*update failed*offline*'
        }
    }

    Describe 'Tab completion' {
        It 'completes folder names from the index' {
            $m = (TabExpansion2 'dc al' 5).CompletionMatches.CompletionText
            $m | Should -Contain 'alpha'
        }
        It 'completes command names in the first position' {
            $m = (TabExpansion2 'dc na' 5).CompletionMatches.CompletionText
            $m | Should -Contain 'nano'
        }
        It 'lists a name once even if several folders share it' {
            @((TabExpansion2 'dc gam' 6).CompletionMatches.CompletionText | Where-Object { $_ -eq 'gamma' }).Count | Should -Be 1
        }
    }

    Describe 'inline predictor (PowerShell 7.2+)' -Skip:($PSVersionTable.PSVersion -lt [version]'7.2') {
        It 'compiles and identifies itself' {
            Add-Type -TypeDefinition $script:DcPredictorSource
            ([DcPredictor]::new()).Name | Should -Be 'dc'
        }
    }
}
