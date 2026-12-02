# hpt (PowerShell 5.1 and 7+). Dot-source this file from your profile.
#   hpt NAME            go to the folder called NAME
#   hpt COMMAND TARGET  run COMMAND (code, claude, opencode, ...: hpt-helper commands) in TARGET
#   hpt --update        update hpt to the latest release
#   hpt ignore NAME     never index folders called NAME
#   hpt PATH            same as Set-Location PATH (hpt .., hpt -, hpt ~/x; "hpt cd PATH" also works)
# It is a function because only the shell itself can change its own directory.

function Get-HptHelper {
    if ($env:HPT_HELPER) { return $env:HPT_HELPER }
    return 'hpt-helper'
}

function Get-HptSettingsDir {
    if ($env:HPT_CONFIG_DIR) { return $env:HPT_CONFIG_DIR }
    return (Join-Path $HOME '.hpt')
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
        $installer = Invoke-RestMethod -UseBasicParsing 'https://raw.githubusercontent.com/debarjunthakur/hpt/main/install/install.ps1'
        & ([scriptblock]::Create($installer)) -Update
    } catch { Write-Error "hpt: update failed: $_" }
    finally { $env:HPT_INSTALL_DIR = $previous }
}

# Path-like targets are literal paths: no index lookup.
function Test-HptPathLike([string]$Target) {
    return ($Target -in @('.', '..', '~')) -or $Target.StartsWith('~/') -or $Target.StartsWith('~\') -or
        $Target.StartsWith('/') -or $Target.StartsWith('\') -or $Target.Contains('/') -or $Target.Contains('\') -or
        ($Target -match '^[A-Za-z]:')
}

function Test-HptInteractive { return -not [Console]::IsInputRedirected }
function Read-HptAnswer([string]$Prompt) { Write-Host -NoNewline $Prompt; return [Console]::In.ReadLine() }

# Several matches: fzf if installed, else a numbered list. Enter cancels (returns $null).
function Select-HptMatch([string[]]$Matches_) {
    if (-not (Test-HptInteractive)) {
        Write-Error "hpt: several folders match; run interactively to choose:`n  $($Matches_ -join "`n  ")"
        return $null
    }
    if (Get-Command fzf -CommandType Application -ErrorAction SilentlyContinue) {
        $choice = $Matches_ | & fzf --height=40% --reverse --prompt='hpt> '
        if ($choice) { return $choice }
        return $null
    }
    for ($i = 0; $i -lt $Matches_.Count; $i++) { Write-Host ('{0,3}) {1}' -f ($i + 1), $Matches_[$i]) }
    $answer = Read-HptAnswer "Pick 1-$($Matches_.Count) (Enter cancels): "
    $n = 0
    if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $Matches_.Count) { return $Matches_[$n - 1] }
    return $null
}

# Returns the folder for TARGET, or $null after writing an error.
function Resolve-HptTarget([string]$Target) {
    if (Test-HptPathLike $Target) {
        $p = $Target
        if ($p -eq '~') { $p = $HOME } elseif ($p.StartsWith('~/') -or $p.StartsWith('~\')) { $p = Join-Path $HOME $p.Substring(2) }
        if (Test-Path -LiteralPath $p -PathType Container) { return (Resolve-Path -LiteralPath $p).ProviderPath }
        Write-Error "hpt: no such folder: $Target"
        return $null
    }
    $found = @(& (Get-HptHelper) query $Target 2>$null)
    if ($LASTEXITCODE -ne 0 -or $found.Count -eq 0) {
        Write-Error "hpt: no folder named '$Target' (new folders appear on their own while the watcher runs; otherwise run: hpt-helper scan)"
        return $null
    }
    if ($found.Count -eq 1) { return $found[0] }
    return (Select-HptMatch $found)
}

function Show-HptUsage {
    Write-Host @'
usage: hpt                      go to the home folder
       hpt NAME                 go to the folder called NAME (picker when several match)
       hpt COMMAND TARGET       run COMMAND in TARGET (code, claude, opencode, ...; list: hpt-helper commands)
       hpt ignore NAME...       never index folders called NAME (hpt ignore AppData)
       hpt PATH                 same as Set-Location PATH (hpt .., hpt ../.., hpt ~, hpt -, hpt C:\x)
       hpt cd PATH              the same, spelled out
       hpt --update             update hpt to the latest release
flags: --cd     always change this shell to the folder after COMMAND, no question
       --no-cd  never change this shell's folder after COMMAND, no question
TARGET is a name from the index, or a path (., .., ../.., ~, anything with a slash).
'@
}

function hpt {
    $mode = ''
    $rest = @()
    foreach ($a in $args) {
        if ($a -eq '--cd') { $mode = 'cd' }
        elseif ($a -eq '--no-cd') { $mode = 'nocd' }
        elseif ($a -eq '--help' -or $a -eq '-h') { Show-HptUsage; return }
        elseif ($a -eq '--update') { Update-Hpt; return }
        else { $rest += [string]$a }
    }

    if ($rest.Count -eq 0) { Set-Location -LiteralPath $HOME; return }
    if ($rest.Count -eq 1) {
        if ($rest[0] -eq 'cd') { Set-Location -LiteralPath $HOME; return }
        if ($rest[0] -eq '-') { Set-Location -; return } # previous folder (PowerShell 6.2+)
        $dir = Resolve-HptTarget $rest[0]
        if ($dir) { Set-Location -LiteralPath $dir }
        return
    }
    if ($rest[0] -eq 'cd') {
        $p = Resolve-HptCdPath $rest[1..($rest.Count - 1)]
        if ($p -eq '-') { Set-Location - } else { Set-Location -LiteralPath $p }
        return
    }

    if ($rest[0] -eq 'ignore') { & (Get-HptHelper) ignore $rest[1..($rest.Count - 1)]; return }

    $cmds = Get-HptCommands
    $name = $rest[0]
    if (-not $cmds.Contains($name)) {
        Write-Error "hpt: unknown command '$name'. Known commands: cd ignore $($cmds.Keys -join ' ')`n    Add more to $(Join-Path (Get-HptSettingsDir) 'commands'), or use: hpt NAME"
        return
    }
    if ($rest.Count -gt 2) { Write-Error 'hpt: too many arguments'; Show-HptUsage; return }
    $dir = Resolve-HptTarget $rest[1]
    if (-not $dir) { return }

    $program = $cmds[$name][0]
    $cmdArgs = @($cmds[$name] | Select-Object -Skip 1)
    Push-Location -LiteralPath $dir
    try { & $program @cmdArgs } finally { Pop-Location }

    if ($mode -eq 'cd') { Set-Location -LiteralPath $dir }
    elseif ($mode -ne 'nocd' -and (Test-HptInteractive) -and ((Get-Item -LiteralPath $dir).FullName -ne (Get-Location).ProviderPath)) {
        $answer = Read-HptAnswer 'Do you want that location opened in this shell session as well? [y/N] '
        if ($answer -match '^(y|yes)$') { Set-Location -LiteralPath $dir }
    }
}

# hpt cd PATH: a literal path, like Set-Location. "-" goes back (PowerShell 6.2+).
function Resolve-HptCdPath([string[]]$Parts) {
    $p = $Parts -join ' '
    if ($p -eq '~') { return $HOME }
    if ($p.StartsWith('~/') -or $p.StartsWith('~\')) { return (Join-Path $HOME $p.Substring(2)) }
    return $p
}

# --- Tab completion ---------------------------------------------------------

Register-ArgumentCompleter -CommandName hpt -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)
    $words = @($commandAst.CommandElements | ForEach-Object { $_.ToString() })
    $index = $words.Count - 1
    if ($wordToComplete -eq '') { $index = $words.Count }
    if ($index -gt 2) { return }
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
        (@('cd', 'ignore') + (Get-HptCommands).Keys) | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object { & $makeResult $_ 'command' }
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
