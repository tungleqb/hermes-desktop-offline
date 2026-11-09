<#
  recover-gateway.ps1 - offline gateway recovery for the Hermes portable bundle.

  Fixes the failure modes that make the desktop show
  "Hermes couldn't start / hermes gateway ensure produced no result (exit N)":

    1. A gateway process that is alive but belongs to a DIFFERENT Windows logon
       session (session 0 = boot-time task, service, or elevated run). The desktop
       refuses it with gateway_other_session and no session can be opened.
    2. Stale gateway bookkeeping (gateway.pid / gateway.lock / gateway_state.json)
       pointing at a process that no longer exists, so every later discovery attempt
       keeps probing a dead control pipe.
    3. More than one gateway running against the same payload, so the desktop attaches
       to the wrong instance.
    4. A profile pin (active_profile) naming a profile that no longer exists, which
       makes `hermes gateway ensure` fail with exit 1 before it emits any JSON.
    5. A platform (e.g. Telegram) whose token is revoked, which aborts gateway startup
       with startup_failed before the desktop can connect.

  Usage:
    .\recover-gateway.ps1                 # repair the bundle's own data home
    .\recover-gateway.ps1 -AllHomes       # sweep every Hermes home on the machine
    .\recover-gateway.ps1 -StopForeign    # terminate foreign-session / duplicate gateways
    .\recover-gateway.ps1 -TelegramOff    # disable the Telegram platform
    .\recover-gateway.ps1 -DryRun         # report only, change nothing
#>
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [string]$DataHome = "",
    [switch]$AllHomes,
    [switch]$StopForeign,
    [switch]$TelegramOff,
    [switch]$NoEnsure,
    [switch]$Quiet,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

function Say($msg)  { if (-not $Quiet) { Write-Host $msg } }
function Warn($msg) { if (-not $Quiet) { Write-Host "  ! $msg" -ForegroundColor Yellow } }
function Ok($msg)   { if (-not $Quiet) { Write-Host "  ok $msg" -ForegroundColor Green } }

# --- locate the bundled Hermes CLI -------------------------------------------
function FindCli([string]$root)
{
    # The CLI shim is the plain hermes.exe (the -agent / -acp variants are other
    # entry points and do not accept `gateway ensure`).
    $bin = Join-Path $root "app\resources\agent-payload\bin"
    if (Test-Path -LiteralPath $bin) {
        foreach ($name in @("hermes.exe", "hermes-cli.exe")) {
            $candidate = Join-Path $bin $name
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
    }
    $trampoline = Join-Path $root "data\bin\hermes.exe"
    if (Test-Path -LiteralPath $trampoline) { return $trampoline }
    return $null
}

# --- Windows logon session of a process --------------------------------------
function LoadSessionProbe()
{
    $src = @"
using System.Runtime.InteropServices;
public class HermesSessionProbe {
  [DllImport("kernel32.dll")]
  public static extern int ProcessIdToSessionId(int pid, out int sid);
}
"@
    $path = Join-Path $env:TEMP "hermes-session-probe.cs"
    Set-Content -LiteralPath $path -Value $src
    Add-Type -LiteralPath $path -ErrorAction Stop
}

function Get-ProcessSession([int]$procId)
{
    $sid = -1
    try { [HermesSessionProbe]::ProcessIdToSessionId($procId, [ref]$sid) | Out-Null } catch { }
    return $sid
}

function Test-ProcessAlive([int]$procId)
{
    if ($procId -le 0) { return $false }
    return [bool](Get-CimInstance Win32_Process -Filter "ProcessId = $procId" -ErrorAction SilentlyContinue)
}

# --- the homes to repair -------------------------------------------------------
function ResolveHomes([string]$root, [string]$DataHome)
{
    $Homes = @()

    if ($DataHome) {
        $Homes += $DataHome
    } else {
        $ini = Join-Path $root "config\hermes-portable.ini"
        if (Test-Path -LiteralPath $ini) {
            $line = Select-String -LiteralPath $ini -Pattern "^\s*data_root\s*=(.*)$" | Select-Object -First 1
            if ($line) { $Homes += $line.Matches[0].Groups[1].Value.Trim() }
        }
        if ($Homes.Count -eq 0) { $Homes += Join-Path $root "data" }
    }

    if ($AllHomes) {
        $parent = Split-Path -Parent $root
        foreach ($dir in Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue) {
            $candidate = Join-Path $dir.FullName "data"
            if ((Test-Path -LiteralPath (Join-Path $candidate "config.yaml")) -or
                (Test-Path -LiteralPath (Join-Path $candidate "gateway_state.json"))) {
                if ($Homes -notcontains $candidate) { $Homes += $candidate }
            }
        }
        foreach ($extra in @("$env:USERPROFILE\.hermes", "$env:LOCALAPPDATA\hermes")) {
            if ((Test-Path -LiteralPath $extra) -and ($Homes -notcontains $extra)) { $Homes += $extra }
        }
    }
    return $Homes
}

# --- PID recorded by a home's gateway bookkeeping ----------------------------
function ReadRecordedPid([string]$TargetHome)
{
    foreach ($f in @("gateway.pid", "gateway_state.json")) {
        $p = Join-Path $TargetHome $f
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $raw = (Get-Content -LiteralPath $p -Raw -ErrorAction SilentlyContinue)
        if (-not $raw) { continue }
        $raw = $raw.Trim()
        if ($raw -match '^\d+$') { return [int]$raw }
        try {
            $obj = ConvertFrom-Json $raw
            if ($obj.pid) { return [int]$obj.pid }
        } catch { }
    }
    return $null
}

# --- is a live process really the gateway the record claims? -----------------
function Test-RecordedGateway([int]$procId, [string]$rawRecord)
{
    $proc = Get-CimInstance Win32_Process -Filter "ProcessId = $procId" -ErrorAction SilentlyContinue
    if (-not $proc) { return $false }
    $cmd = $proc.CommandLine
    if (-not $cmd) { return $false }
    if ($rawRecord) {
        try {
            $obj = ConvertFrom-Json $rawRecord
            if ($obj.argv) {
                $tail = ($obj.argv | Select-Object -Last 2) -join " "
                if ($cmd -notmatch [regex]::Escape($tail)) { return $false }
            }
        } catch { }
    }
    return $cmd -match "hermes_cli\.main" -and $cmd -match "gateway\s+(run|start)"
}

# --- every gateway process we can see on the machine -------------------------
function Get-GatewayProcesses
{
    $found = @()
    $filter = "Name = 'python.exe' OR Name = 'hermes.exe' OR Name = 'hermes-bf0203a.exe'"
    foreach ($proc in Get-CimInstance Win32_Process -Filter $filter -ErrorAction SilentlyContinue) {
        $cmd = $proc.CommandLine
        if (-not $cmd) { continue }
        if ($cmd -notmatch "hermes_cli\.main") { continue }
        if ($cmd -notmatch "gateway\s+(run|start|ensure)") { continue }
        $found += [pscustomobject]@{
            Pid     = $proc.ProcessId
            Session = Get-ProcessSession $proc.ProcessId
            Cmd     = $cmd
        }
    }
    return $found
}

# --- safe removal: a lock held by a live gateway must not be forced ---------
function Remove-StaleFile([string]$path, [string]$label)
{
    try {
        Remove-Item -LiteralPath $path -Force -ErrorAction Stop
        Ok "cleared $label"
    } catch {
        Warn "could not remove $label - a live gateway still holds it"
    }
}

# --- one home ---------------------------------------------------------------
function RepairHome([string]$TargetHome, [string]$cli)
{
    Say "--- $TargetHome"

    if (-not (Test-Path -LiteralPath $TargetHome)) {
        Warn "home does not exist - the gateway creates it on first run"
        return
    }

    # 1. profile pin naming a deleted profile -> exit 1
    $activeProfile = Join-Path $TargetHome "active_profile"
    if (Test-Path -LiteralPath $activeProfile) {
        $name = (Get-Content -LiteralPath $activeProfile -ErrorAction SilentlyContinue | Select-Object -First 1).Trim()
        $profileDir = Join-Path $TargetHome "profiles\$name"
        if ($name -and $name -ne "default" -and -not (Test-Path -LiteralPath $profileDir)) {
            Warn "active_profile '$name' names a profile that no longer exists (the exit-1 'check the profile' failure)"
            if (-not $DryRun) { Remove-StaleFile $activeProfile "active_profile" }
        }
    }

    # 2. gateway bookkeeping that points at a dead or unreachable process
    $recorded = ReadRecordedPid $TargetHome
    if ($recorded) {
        $rawRecord = ""
        foreach ($f in @("gateway.pid", "gateway_state.json")) {
            $p = Join-Path $TargetHome $f
            if (Test-Path -LiteralPath $p) {
                $rawRecord = (Get-Content -LiteralPath $p -Raw -ErrorAction SilentlyContinue)
                if ($rawRecord) { break }
            }
        }
        if (-not (Test-ProcessAlive $recorded)) {
            Warn "gateway bookkeeping points at PID $recorded which no longer exists (stale state)"
            if (-not $DryRun) { Clear-GatewayState $TargetHome }
        } elseif (-not (Test-RecordedGateway $recorded $rawRecord)) {
            Warn "gateway bookkeeping points at PID $recorded which is not a gateway process (stale state)"
            if (-not $DryRun) { Clear-GatewayState $TargetHome }
        } else {
            $session = Get-ProcessSession $recorded
            if ($session -lt 0) {
                Warn "gateway owner PID $recorded has an unreadable logon session"
            } elseif ($session -ne $ownSession) {
                Warn "gateway owner PID $recorded is in logon session $session (this app runs in session $ownSession)"
                if ($TargetHome -eq $Keeper) {
                    Warn "the keeper is in another logon session - the desktop cannot attach to it"
                }
                if ($StopForeign -and -not $DryRun) {
                    try { Stop-Process -Id $recorded -Force -ErrorAction Stop; Ok "stopped foreign gateway PID $recorded" }
                    catch { Warn "could not stop PID ${recorded}: $($_.Message)" }
                } else {
                    Warn "rerun with -StopForeign to terminate it"
                }
            } else {
                Say "gateway owner PID $recorded is live in this logon session"
            }
        }
    } elseif (-not $DryRun) {
        Clear-GatewayState $TargetHome
    }

    # 3. duplicate gateways sharing one payload: Hermes supports exactly one
    #    gateway process per machine, so everything except the keeper is stopped.
    if ($allGateways.Count -gt 1) {
        Warn "$($allGateways.Count) gateway processes are running on this machine. Hermes supports one gateway per machine."
        if ($StopForeign -and -not $DryRun) {
            foreach ($g in $allGateways) {
                if ($g.Pid -eq $keeper) { continue }
                try { Stop-Process -Id $g.Pid -Force -ErrorAction Stop; Ok "stopped duplicate gateway PID $($g.Pid)" }
                catch { Warn "could not stop PID $($g.Pid): $($_.Message)" }
            }
        }
    }

    # 4. a platform with dead credentials aborts the whole gateway
    $config = Join-Path $TargetHome "config.yaml"
    if ($TelegramOff -and (Test-Path -LiteralPath $config)) {
        $text = Get-Content -LiteralPath $config -Raw
        if ($text -match "(?m)^\s*telegram:") {
            if ($DryRun) { Warn "would set telegram.enabled: false" }
            else {
                $updated = $text -replace "(?m)^(\s*)telegram:\s*$", "`$1telegram:`n`$1  enabled: false"
                Set-Content -LiteralPath $config -Value $updated -Encoding UTF8
                Ok "telegram platform disabled"
            }
        }
    }

    # 5. prove the gateway can come up (only for the home we are meant to use)
    if (-not $cli) { Warn "no Hermes CLI found in the bundle - cannot test the gateway"; return }
    if ($DryRun -or $NoEnsure) { return }
    if (-not $PrimaryHome -or $TargetHome -ne $PrimaryHome) { return }

    $env:HERMES_HOME = $TargetHome
    $out = & $cli gateway ensure --json 2>&1
    $text = ($out | Out-String).Trim()
    if ($text -match '"state"\s*:\s*"ready"') {
        $endpoint = if ($text -match '"api_origin"\s*:\s*"([^"]+)"') { $Matches[1] } else { "unknown" }
        Ok "gateway ready at $endpoint"
    } else {
        Warn "gateway ensure did not return ready:"
        Write-Host $text
    }
}

function Clear-GatewayState([string]$TargetHome)
{
    foreach ($f in @("gateway.pid", "gateway.lock", "gateway_state.json", "gateway-starts.log")) {
        $p = Join-Path $TargetHome $f
        if (Test-Path -LiteralPath $p) { Remove-StaleFile $p $f }
    }
}

LoadSessionProbe
$ownSession = Get-ProcessSession $PID
$cli = FindCli $Root
if (-not $cli) { Say "No Hermes CLI found under $Root. Pass -Root <bundle root>." ; exit 1 }
Say "CLI: $cli"
Say "This app runs in Windows logon session $ownSession"

$Homes = @(ResolveHomes $Root $DataHome)
$PrimaryHome = $Homes[0]
Say "Primary home: $PrimaryHome"

# Hermes supports exactly ONE gateway process per machine. Decide the keeper
# before touching anything, so sweeping a secondary home never stops the
# gateway the desktop is actually using.
function PickKeeper([string]$primary, [array]$gateways, [int]$own)
{
    $recorded = ReadRecordedPid $primary
    if ($recorded -and (Test-ProcessAlive $recorded)) {
        $s = Get-ProcessSession $recorded
        if ($s -lt 0 -or $s -eq $own) { return $recorded }
    }
    foreach ($g in $gateways) {
        if ($g.Session -eq $own -and $g.Cmd -match [regex]::Escape($primary)) { return $g.Pid }
    }
    foreach ($g in $gateways) {
        if ($g.Session -eq $own) { return $g.Pid }
    }
    return $null
}

$allGateways = @(Get-GatewayProcesses)
$Keeper = PickKeeper $PrimaryHome $allGateways $ownSession
if ($Keeper) { Say "Gateway to keep: PID $Keeper" }
else { Say "No gateway in this logon session - every gateway found belongs to another session." }

$foreign = $allGateways | Where-Object { $_.Pid -ne $Keeper -and $_.Session -ge 0 -and $_.Session -ne $ownSession }
if ($foreign.Count -gt 0) {
    Warn "$($foreign.Count) gateway process(es) live in another logon session: " +
        (($foreign | ForEach-Object { "PID $($_.Pid) (session $($_.Session))" }) -join ", ")
    Warn "The desktop cannot attach to them - rerun with -StopForeign to terminate them."
}

foreach ($TargetHome in $Homes) { RepairHome $TargetHome $cli }

Say ""
Say "Launch Hermes with launcher\HermesPortable.exe - it pins HERMES_HOME to the bundle data"
Say "root and clears stale gateway state before starting, so the desktop talks to one gateway."

