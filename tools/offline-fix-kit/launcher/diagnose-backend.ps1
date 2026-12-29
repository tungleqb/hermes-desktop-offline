<#
  diagnose-backend.ps1 - read-only triage for "backend checkingâ€¦" that never finishes.

  Run this on the offline machine, from the extracted bundle root:
    powershell -NoProfile -ExecutionPolicy Bypass -File launcher\diagnose-backend.ps1

  It answers four questions:
    1. Which launcher/build do you actually have (hardened or the original ZIP)?
    2. How many HERMES_HOMEs exist on the machine and which one the app uses?
    3. How many gateway processes are running, and in which Windows logon session?
    4. What does `hermes gateway ensure --json` report, and how long does it take?

  Nothing here changes any file. Use recover-gateway.ps1 to repair.
#>
param(
    [string]$Root = "",
    [switch]$ShowLogs
)

$ErrorActionPreference = "Continue"

if (-not $Root) {
    $Root = if ($env:HERMES_PORTABLE_ROOT) { $env:HERMES_PORTABLE_ROOT } else { Split-Path -Parent $PSScriptRoot }
}
if (-not $Root) { $Root = (Get-Location).Path }

function Line($text) { Write-Host $text }
function Bad($text)  { Write-Host "  ! $text" -ForegroundColor Red }
function Good($text) { Write-Host "  ok $text" -ForegroundColor Green }

Line "Hermes offline backend diagnosis"
Line "Install root : $Root"
Line ""

# --- 1. which build is installed ---------------------------------------------
$launcherCmd = Join-Path $Root "launcher\HermesPortable.cmd"
$recover     = Join-Path $Root "launcher\recover-gateway.ps1"
Line "[1] Launcher build"
if (Test-Path -LiteralPath $launcherCmd) {
    $size = (Get-Item -LiteralPath $launcherCmd).Length
    if ($size -lt 900) {
        Bad "launcher\HermesPortable.cmd is $size bytes - this is the ORIGINAL unpatched launcher."
        Bad "It does not clear gateway state. Copy the patched bundle or apply-fix kit instead."
    } else {
        Good "launcher\HermesPortable.cmd is $size bytes - hardened launcher present."
    }
} else {
    Bad "launcher\HermesPortable.cmd missing"
}
if (Test-Path -LiteralPath $recover) { Good "recover-gateway.ps1 present" }
else { Bad "recover-gateway.ps1 missing - run apply-fix.ps1 or use the patched ZIP" }

# --- 2. every HERMES_HOME on the machine -------------------------------------
Line ""
Line "[2] Hermes homes found on this machine"
$homes = New-Object System.Collections.Generic.List[string]
$candidate = Join-Path $Root "data"
if (Test-Path -LiteralPath $candidate) { $homes.Add($candidate) }
foreach ($extra in @("$env:USERPROFILE\.hermes", "$env:LOCALAPPDATA\hermes")) {
    if ((Test-Path -LiteralPath $extra) -and -not $homes.Contains($extra)) { $homes.Add($extra) }
}
$parent = Split-Path -Parent $Root
if ($parent -and (Test-Path -LiteralPath $parent)) {
    foreach ($dir in Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue) {
        $d = Join-Path $dir.FullName "data"
        if ((Test-Path -LiteralPath (Join-Path $d "config.yaml")) -and -not $homes.Contains($d)) { $homes.Add($d) }
    }
}
if ($env:HERMES_HOME) { Line "  HERMES_HOME env var is set to: $env:HERMES_HOME" }
foreach ($h in $homes) {
    $pidFile = Join-Path $h "gateway.pid"
    $state   = Join-Path $h "gateway_state.json"
    $record  = ""
    if (Test-Path -LiteralPath $pidFile) { $record = (Get-Content -LiteralPath $pidFile -Raw -ErrorAction SilentlyContinue).Trim() }
    elseif (Test-Path -LiteralPath $state) { $record = (Get-Content -LiteralPath $state -Raw -ErrorAction SilentlyContinue).Trim() }
    Line "  $h$(if ($record) { "  (gateway record: $record)" } else { "  (no gateway record)" })"
}
if ($homes.Count -gt 1) { Bad "$($homes.Count) separate Hermes homes exist. Each spawns its own gateway; only one gateway per machine is supported." }

# --- 3. gateway processes and their logon sessions ---------------------------
Line ""
Line "[3] Gateway processes running now"
$src = @"
using System.Runtime.InteropServices;
public class HermesSessionProbe {
  [DllImport("kernel32.dll")]
  public static extern int ProcessIdToSessionId(int pid, out int sid);
}
"@
$probeSrc = Join-Path $env:TEMP "hermes-session-probe.cs"
Set-Content -LiteralPath $probeSrc -Value $src -Encoding UTF8
try { Add-Type -LiteralPath $probeSrc -ErrorAction Stop } catch { Bad "could not compile the logon-session probe: $_" }
$probe = [HermesSessionProbe]

$gateways = @()
foreach ($proc in Get-CimInstance Win32_Process -Filter "Name = 'python.exe' OR Name = 'hermes.exe' OR Name = 'hermes-bf0203a.exe'" -ErrorAction SilentlyContinue) {
    $cmd = $proc.CommandLine
    if (-not $cmd) { continue }
    if ($cmd -notmatch "hermes_cli\.main") { continue }
    if ($cmd -notmatch "gateway\s+(run|start|ensure)") { continue }
    $kind = if ($cmd -match "gateway\s+(run|start)") { "owner" } else { "client (ensure)" }
    $sid = -1
    try { $probe::ProcessIdToSessionId($proc.ProcessId, [ref]$sid) | Out-Null } catch { }
    $gateways += [pscustomobject]@{ Pid = $proc.ProcessId; Session = $sid; Kind = $kind; Cmd = ($cmd -replace '\s+', ' ') }
}
$owners = @($gateways | Where-Object { $_.Kind -eq "owner" })
$ownSession = -1
try { $probe::ProcessIdToSessionId($PID, [ref]$ownSession) | Out-Null } catch { }
Line "  This console runs in Windows logon session $ownSession"
if ($gateways.Count -eq 0) {
    Line "  no gateway process is running (cold start expected: 10-25 s)"
} else {
    foreach ($g in $gateways) {
        $note = if ($g.Session -ne $ownSession) { "  <-- different logon session, the desktop cannot attach to it" } else { "" }
        Line "  PID $($g.Pid) session $($g.Session) [$($g.Kind)]$note"
    }
    if (($owners | Where-Object { $_.Session -ne $ownSession }).Count -gt 0) {
        Bad "At least one gateway owner belongs to another logon session (session 0 boot task / elevated run). Run recover-gateway.ps1 -StopForeign."
    }
    if ($owners.Count -gt 1) { Bad "$($owners.Count) gateway owners are running at once. Hermes supports exactly one." }
}

# --- 4. ask the CLI directly -----------------------------------------------
Line ""
Line "[4] hermes gateway ensure --json"
$cli = Join-Path $Root "app\resources\agent-payload\bin\hermes.exe"
if (-not (Test-Path -LiteralPath $cli)) {
    $cli = (Get-ChildItem -LiteralPath (Join-Path $Root "app\resources\agent-payload\bin") -Filter "hermes*.exe" -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
}
if (-not $cli) { Bad "no bundled CLI shim found under app\resources\agent-payload\bin"; exit 1 }

$dataHome = if (Test-Path -LiteralPath (Join-Path $Root "data")) { Join-Path $Root "data" } else { $homes[0] }
$env:HERMES_HOME = $dataHome
Line "  using HERMES_HOME=$dataHome"

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$out = (& $cli gateway ensure --json 2>&1 | Out-String).Trim()
$sw.Stop()
Line "  elapsed: $([math]::Round($sw.Elapsed.TotalSeconds, 1)) s (desktop deadline is 60 s + 15 s grace)"
try {
    $payload = $out | ConvertFrom-Json
    Line "  state=$($payload.state) reason_code=$($payload.reason_code)"
    if ($payload.detail) { Bad "detail: $($payload.detail)" }
    if ($payload.endpoint) { Good "endpoint: $($payload.endpoint.api_origin)" }
    if ($payload.state -eq "ready") { Good "gateway is reachable - the hang is elsewhere (renderer/WS or a stale UI panel)" }
    elseif ($payload.state -in @("starting", "draining")) { Bad "gateway never reached ready inside the deadline. Cold start is too slow on this machine - see notes below." }
    else { Bad "gateway refused: $($payload.state) / $($payload.reason_code)" }
} catch {
    Bad "ensure produced no JSON:"
    Write-Host $out
}

# --- 5. logs ---------------------------------------------------------------
if ($ShowLogs) {
    Line ""
    Line "[5] last lines of data\logs\gateway.log"
    $log = Join-Path $dataHome "logs\gateway.log"
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 30 }
    else { Line "  (no gateway.log yet)" }
}

# --- 5. gateway log tail -------------------------------------------------------
$log = Join-Path $dataHome "logs\gateway.log"
if (Test-Path -LiteralPath $log) {
    Line ""
    Line "[5] refusal patterns in logs\gateway.log"
    $hits = Select-String -LiteralPath $log -Pattern "gateway_other_session|produced no result|deadline|startup_failed|does not exist" |
            Select-Object -Last 8
    if ($hits) { foreach ($h in $hits) { Bad ($h.Line -replace '\s+', ' ') } }
    else { Good "no gateway refusal patterns logged" }
    if ($ShowLogs) { Get-Content -LiteralPath $log -Tail 20 }
}

Line ""
Line "Fix, in order:"
Line "  powershell -NoProfile -ExecutionPolicy Bypass -File launcher\recover-gateway.ps1 -AllHomes -StopForeign -TelegramOff"
Line "  powershell -NoProfile -ExecutionPolicy Bypass -File launcher\verify-offline.ps1"
Line "  then launch with launcher\HermesPortable.cmd (never app\hermes-bf0203a.exe directly)"
Line ""
Line "If ensure is ready but the UI still spins, the cold boot is over the 60 s deadline:"
Line "  1. Add an antivirus exclusion for the install folder (the payload holds ~62k files incl. a full CPython venv)."
Line "  2. Pre-warm once, from cmd:"
Line "     set HERMES_HOME=<install>\data"
Line "     <install>\app\resources\agent-payload\bin\hermes.exe gateway ensure --json --timeout 180"
Line "  3. Keep only ONE Hermes install on the machine - multiple copies each spawn their own gateway."

