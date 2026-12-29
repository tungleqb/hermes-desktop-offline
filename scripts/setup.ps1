<#
  setup.ps1 - First-run wizard for Hermes Desktop Offline (portable).
  - Chooses data/work/cache paths (customizable)
  - Seeds config, materializes payload (copy or junction)
  - Runs verify-offline.ps1
  Usage:
    .\launcher\setup.ps1                       # interactive
    .\launcher\setup.ps1 -DataRoot E:\hermes-data -WorkRoot E:\hermes-work -NonInteractive
#>
param(
  [string]$DataRoot = "",
  [string]$WorkRoot = "",
  [string]$CacheRoot = "",
  [string]$LocalBaseUrl = "http://127.0.0.1:11434/v1",
  [string]$LocalModel = "",
  [int]$GatewayPort = 0,               # advisory only; the gateway binds an ephemeral loopback port
  [string]$Placement = "copy",          # copy | junction
  [switch]$NonInteractive,
  [switch]$ResetPaths
)
$ErrorActionPreference = 'Stop'
$root = if ($env:HERMES_PORTABLE_ROOT) { $env:HERMES_PORTABLE_ROOT } else { Split-Path -Parent $PSScriptRoot }
if ($root -eq '') { $root = (Get-Location).Path }

function IsLocalNTFS([string]$p) {
  try {
    $d = Get-Item -Path $p
    while (-not $d.Parent) { $d = $d.Parent }
    $drive = Get-PSDrive -Name $d.Name
    return ($drive.Root -match '^[A-Z]:\\$')
  } catch { return $false }
}

Write-Host "Hermes Desktop Offline - setup"
Write-Host "Install root: $root"

# 1. integrity
if (Test-Path "$root\checksums.sha256") {
  Write-Host "Verifying payload checksums..."
  $bad = 0
  foreach ($line in Get-Content "$root\checksums.sha256") {
    if (-not $line) { continue }
    $h, $rel = $line -split '  ', 2
    $f = Join-Path $root $rel
    if (-not (Test-Path -LiteralPath $f)) { Write-Host "  MISSING: $rel"; $bad++; continue }
    if ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLower() -ne $h.ToLower()) { Write-Host "  MISMATCH: $rel"; $bad++ }
  }
  if ($bad -gt 0) { Write-Host "WARNING: $bad file(s) failed integrity check." } else { Write-Host "  OK" }
}

# 2. paths
if (-not $DataRoot) {
  $DataRoot = if ($NonInteractive) { "$root\data" } else { Read-Host "Data root (HERMES_HOME) [default $root\data]" }
  if (-not $DataRoot) { $DataRoot = "$root\data" }
}
if (-not $WorkRoot) {
  $WorkRoot = if ($NonInteractive) { "$root\work" } else { Read-Host "Work root (agent cwd) [default $root\work]" }
  if (-not $WorkRoot) { $WorkRoot = "$root\work" }
}
if (-not $CacheRoot) { $CacheRoot = "$root\cache" }

foreach ($p in @($DataRoot, $WorkRoot, $CacheRoot)) {
  if (Test-Path $p) {
    $item = Get-Item $p
    if ($item.LinkType) { throw "Refusing symlink/junction data path: $p" }
  }
  New-Item -ItemType Directory -Force -Path $p | Out-Null
  # write test
  $probe = Join-Path $p ".hermes-write-probe"
  Set-Content -Path $probe -Value "ok"
  Remove-Item $probe -Force
}

# 3. seed config (never overwrite)
$cfg = Join-Path $DataRoot "config.yaml"
if (-not (Test-Path $cfg)) {
  [System.IO.File]::WriteAllBytes($cfg, [System.IO.File]::ReadAllBytes("$root\config\config.yaml.template"))
  Write-Host "Seeded config: $cfg"
} else {
  Write-Host "Existing config kept: $cfg"
}

# 4. provider preset
if ($LocalBaseUrl) {
  $text = [System.IO.File]::ReadAllText($cfg)
  if ($text -notmatch '(?m)^model:') {
    $text = "model:\n  provider: openai-compatible\n  base_url: $LocalBaseUrl\n  model: $LocalModel\n" + $text
  }
  [System.IO.File]::WriteAllText($cfg, $text, [System.Text.Encoding]::UTF8)
}

# 5. payload is embedded in app\resources\agent-payload; optionally expose a
#    convenience junction at <root>\runtime for CLI use.
$embedded = "$root\app\resources\agent-payload"
$runtimeLink = "$root\runtime"
if (Test-Path $embedded) {
  if ($Placement -eq 'junction') {
    if (-not (IsLocalNTFS $root)) { throw "junction placement requires local NTFS; use -Placement copy" }
    if (Test-Path $runtimeLink) { Remove-Item $runtimeLink -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Junction -Path $runtimeLink -Target $embedded | Out-Null
    Write-Host "runtime junction -> $embedded"
  } else {
    Write-Host "payload embedded in app\resources\agent-payload (no junction)"
  }
} else {
  Write-Host "WARNING: embedded agent-payload not found under app\resources"
}

# 6. write ini
if ($GatewayPort -le 0) { $GatewayPort = 8642 }
$iniLines = @(
  "[paths]",
  "install_root = $root",
  "data_root = $DataRoot",
  "work_root = $WorkRoot",
  "cache_root = $CacheRoot",
  "payload_placement = $Placement",
  "",
  "[offline]",
  "mode = lan",
  "local_base_url = $LocalBaseUrl",
  "local_model = $LocalModel",
  "gateway_port = $GatewayPort",
  "allow_lan = true"
)
Set-Content -Path (Join-Path $root "config\hermes-portable.ini") -Value ($iniLines -join "`r`n") -Encoding UTF8
Write-Host ("Wrote " + (Join-Path $root "config\hermes-portable.ini"))

# 7. verify
if (Test-Path "$root\launcher\verify-offline.ps1") {
  & "$root\launcher\verify-offline.ps1" -Root $root
}
Write-Host "Setup complete. Launch: $root\launcher\HermesPortable.cmd"

