# hpt (PowerShell 5.1 and 7+). Dot-source this file from your profile.
#   hpt NAME            go to the folder called NAME
#   hpt COMMAND TARGET  run COMMAND (code, claude, opencode, ...: hpt-helper commands) in TARGET
#   hpt resume [NAME]   go on with the last agent session there
#   hpt --update        update hpt to the latest release
#   hpt ignore NAME     never index folders called NAME
#   hpt PATH            same as Set-Location PATH (hpt .., hpt -, hpt ~/x; "hpt cd PATH" also works)
# It is a function because only the shell itself can change its own directory.

function Get-HptHelper {
    if ($env:HPT_HELPER) { return $env:HPT_HELPER }
    return 'hpt-helper'
}

# Commands come from hpt-helper: the built-in list (_.json) plus your commands file.
# Maps each command name to its program followed by its arguments.
function Get-HptCommands {
    $cmds = [ordered]@{}
    foreach ($line in @(& (Get-HptHelper) commands 2>$null)) {
        $name, $run, $null = $line -split "`t", 3
        $cmds[$name] = @($run -split ' ' | Where-Object { $_ })
    }
    return $cmds
}

# hpt --update: run the installer's update mode on the folder hpt-helper is in.
function Update-Hpt {
    $helper = Get-Command (Get-HptHelper) -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $helper) { Write-Error 'hpt: cannot find hpt-helper'; return }
    $previous = $env:HPT_INSTALL_DIR
    try {
        $env:HPT_INSTALL_DIR = Split-Path -Parent $helper.Source
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
        $base = 'https://raw.githubusercontent.com/debarjunthakur/hpt/main/install'
        if ($env:OS -ne 'Windows_NT') { # PowerShell on macOS or Linux: the sh installer owns the program
            $script = [IO.Path]::GetTempFileName()
            try {
                Invoke-RestMethod -UseBasicParsing "$base/install.sh" -OutFile $script
                & sh $script --update
                if ($LASTEXITCODE -ne 0) { Write-Error 'hpt: update failed' }
            } finally { Remove-Item -LiteralPath $script -Force -ErrorAction SilentlyContinue }
            return
        }
        $installer = Invoke-RestMethod -UseBasicParsing "$base/install.ps1"
        & ([scriptblock]::Create($installer)) -Update
    } catch { Write-Error "hpt: update failed: $_" }
    finally { $env:HPT_INSTALL_DIR = $previous }
}

# Path-like targets are literal paths: Set-Location handles them.
function Test-HptPathLike([string]$Target) {
    return ($Target -in @('.', '..', '~')) -or $Target.StartsWith('~/') -or $Target.StartsWith('~\') -or
        $Target.StartsWith('/') -or $Target.StartsWith('\') -or $Target.Contains('/') -or $Target.Contains('\') -or
        ($Target -match '^[A-Za-z]:')
}

function Test-HptInteractive { return -not [Console]::IsInputRedirected }

# hpt cd PATH: a literal path, like Set-Location. "-" goes back (PowerShell 6.2+).
function Resolve-HptCdPath([string[]]$Parts) {
    $p = $Parts -join ' '
    if ($p -eq '~') { return $HOME }
    if ($p.StartsWith('~/') -or $p.StartsWith('~\')) { return (Join-Path $HOME $p.Substring(2)) }
    return $p
}

# Everything but plain cd is hpt-helper's job; it names a folder when this shell should go there.
function Invoke-HptRun([string[]]$Arguments) {
    # Windows PowerShell mangles "C:\My Dir\" on its way to a program
    if ($PSVersionTable.PSVersion -lt [version]'7.3') {
        $Arguments = @($Arguments | ForEach-Object { if ($_ -match '\s' -and $_.EndsWith('\')) { $_.TrimEnd('\') } else { $_ } })
    }
    $cdFile = [IO.Path]::GetTempFileName()
    $errorFile = [IO.Path]::GetTempFileName()
    try {
        $tty = if (Test-HptInteractive) { '1' } else { '0' }
        & (Get-HptHelper) run --cd-file $cdFile --error-file $errorFile --tty $tty --shell (Get-Process -Id $PID).Path @Arguments
        $code = $LASTEXITCODE
        $dir = [IO.File]::ReadAllText($cdFile).TrimEnd("`r", "`n")
        $message = [IO.File]::ReadAllText($errorFile).TrimEnd("`r", "`n")
        if ($dir) { Set-Location -LiteralPath $dir }
        if ($message) { Write-Error $message }
        $global:LASTEXITCODE = $code
    } finally { Remove-Item -LiteralPath $cdFile, $errorFile -Force -ErrorAction SilentlyContinue }
}

function hpt {
    $flags = @()
    $rest = @()
    foreach ($a in $args) {
        if ($a -eq '--update') { Update-Hpt; return }
        elseif ($a -eq '--cd' -or $a -eq '--no-cd') { $flags += [string]$a }
        else { $rest += [string]$a }
    }
    if ($rest.Count -eq 0) { Set-Location -LiteralPath $HOME; return }
    if ($rest[0] -eq 'cd') {
        if ($rest.Count -eq 1) { Set-Location -LiteralPath $HOME; return }
        $p = Resolve-HptCdPath $rest[1..($rest.Count - 1)]
        if ($p -eq '-') { Set-Location - } else { Set-Location -LiteralPath $p }
        return
    }
    if ($rest.Count -eq 1) {
        if ($rest[0] -eq '-') { Set-Location -; return } # previous folder (PowerShell 6.2+)
        if (Test-HptPathLike $rest[0]) {
            $p = Resolve-HptCdPath $rest
            if (Test-Path -LiteralPath $p -PathType Container) { Set-Location -LiteralPath (Resolve-Path -LiteralPath $p).ProviderPath }
            else { Write-Error "hpt: no such folder: $($rest[0])" }
            return
        }
    }
    Invoke-HptRun ($flags + $rest)
}

# --- Tab completion ---------------------------------------------------------

Register-ArgumentCompleter -CommandName hpt -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)
    $words = @($commandAst.CommandElements | ForEach-Object { $_.ToString() })
    $index = $words.Count - 1
    if ($wordToComplete -eq '') { $index = $words.Count }

    $makeResult = { param($text, $tip) [System.Management.Automation.CompletionResult]::new($text, $text, 'ParameterValue', $tip) }

    $wantsDirs = (Test-HptPathLike $wordToComplete) -or ($index -eq 2 -and $words[1] -eq 'cd')
    if ($wantsDirs) {
        Get-ChildItem -Directory -Path "$wordToComplete*" -ErrorAction SilentlyContinue | ForEach-Object {
            $text = if ($wordToComplete -match '[\\/]') { Join-Path (Split-Path $wordToComplete) $_.Name } else { $_.Name }
            & $makeResult $text $_.FullName
        }
        return
    }
    if ($index -eq 1) {
        (@('cd', 'ignore', 'resume') + (Get-HptCommands).Keys) | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object { & $makeResult $_ 'command' }
    }
    $seen = @{}
    & (Get-HptHelper) complete $wordToComplete 2>$null | ForEach-Object {
        $name, $path = $_ -split "`t", 2
        if ($name -and -not $seen.ContainsKey($name)) {
            $seen[$name] = $true
            $text = if ($name -match '\s') { "'$name'" } else { $name }
            & $makeResult $text $path
        }
    }
}

# --- Inline suggestions (PowerShell 7.2+ with PSReadLine) ---------------------
# The predictor needs a compiled class, which takes a moment, so it is built once
# the first prompt is idle and never delays shell startup.

$script:HptPredictorSource = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem.Prediction;
using System.Threading;

public class HptPredictor : ICommandPredictor
{
    public static string Pipe = "";
    public static string Helper = "hpt-helper";
    public Guid Id { get; } = new Guid("5f3c1d9e-7a41-4c33-9a57-2b0d6a1c8e11");
    public string Name { get { return "hpt"; } }
    public string Description { get { return "hpt folder names"; } }
    public bool CanAcceptFeedback(PredictionClient client, PredictorFeedbackKind feedback) { return false; }
    public void OnSuggestionDisplayed(PredictionClient client, uint session, int countOrIndex) { }
    public void OnSuggestionAccepted(PredictionClient client, uint session, string acceptedSuggestion) { }
    public void OnCommandLineAccepted(PredictionClient client, IReadOnlyList<string> history) { }
    public void OnCommandLineExecuted(PredictionClient client, string commandLine, bool success) { }

    public SuggestionPackage GetSuggestion(PredictionClient client, PredictionContext context, CancellationToken token)
    {
        string input = context.InputAst.Extent.Text;
        if (!input.StartsWith("hpt ")) return default(SuggestionPackage);
        int space = input.LastIndexOf(' ');
        string prefix = input.Substring(space + 1);
        if (prefix.Length == 0 || prefix.IndexOfAny(new[] { '/', '\\', '~', '.' }) >= 0) return default(SuggestionPackage);
        var list = new List<PredictiveSuggestion>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (string line in Complete(prefix))
        {
            string name = line.Split('\t')[0];
            if (name.Length > 0 && !name.Contains(" ") && seen.Add(name))
                list.Add(new PredictiveSuggestion(input.Substring(0, space + 1) + name));
            if (list.Count >= 5) break;
        }
        return list.Count == 0 ? default(SuggestionPackage) : new SuggestionPackage(list);
    }

    static List<string> Complete(string prefix)
    {
        var lines = new List<string>();
        try
        {
            using (var client = new NamedPipeClientStream(".", Pipe, PipeDirection.InOut))
            {
                client.Connect(100);
                var w = new StreamWriter(client) { AutoFlush = true };
                w.Write("complete\t20\tfalse\t" + prefix + "\n");
                var r = new StreamReader(client);
                string l;
                while ((l = r.ReadLine()) != null) lines.Add(l);
            }
        }
        catch (Exception) { }
        return lines;
    }
}
'@

function Register-HptPredictor {
    if ($PSVersionTable.PSVersion -lt [version]'7.2') { return }
    if ($env:OS -ne 'Windows_NT') { return } # it talks to the watcher over a Windows named pipe
    if (-not (Get-Module PSReadLine)) { return }
    $address = (& (Get-HptHelper) address 2>$null)
    if (-not $address) { return }
    # The idle action runs outside this function's scope, so hand it its input through a short-lived global.
    $global:HptPredictorState = @{ Source = $script:HptPredictorSource; Pipe = [IO.Path]::GetFileName($address); Helper = (Get-HptHelper) }
    Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -Action {
        try {
            $state = $global:HptPredictorState
            Add-Type -TypeDefinition $state.Source -ErrorAction Stop
            [HptPredictor]::Pipe = $state.Pipe
            [HptPredictor]::Helper = $state.Helper
            $kind = [System.Management.Automation.Subsystem.SubsystemKind]::CommandPredictor
            [System.Management.Automation.Subsystem.SubsystemManager]::RegisterSubsystem($kind, [HptPredictor]::new())
            if ((Get-PSReadLineOption).PredictionSource.ToString() -eq 'History') { Set-PSReadLineOption -PredictionSource HistoryAndPlugin }
        } catch { }
        Remove-Variable HptPredictorState -Scope Global -ErrorAction SilentlyContinue
    } | Out-Null
}

try { Register-HptPredictor } catch { }
