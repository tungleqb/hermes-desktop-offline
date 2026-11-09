<#
  verify-offline.ps1 - offline readiness checks (no network).
#>
param(
  [string]$Root = (Split-Path -Parent $PSScriptRoot),
  [string]$DataHome = "",
  [switch]$SkipGateway
)
$ErrorActionPreference = 'Continue'
$script:pass = 0; $script:fail = 0

function Check([string]$name, [bool]$ok, [string]$detail) {
  if ($ok) { $script:pass++; Write-Host "[PASS] $name $detail" }
  else { $script:fail++; Write-Host "[FAIL] $name $detail" }
}

if (Test-Path -LiteralPath "$Root\checksums.sha256") {
  $bad = 0; $n = 0
  foreach ($line in Get-Content -LiteralPath "$Root\checksums.sha256") {
    if (-not $line) { continue }
    $n++
    $h, $rel = $line -split '  ', 2
    $f = Join-Path $Root $rel
    if (-not (Test-Path -LiteralPath $f)) { $bad++; continue }
    if ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLower() -ne $h) { $bad++ }
  }
  Check "checksums" ($bad -eq 0) "$n entries, $bad mismatch"
} else {
  Check "checksums" $false "checksums.sha256 missing"
}

$stamp = "$Root\app\resources\install-stamp.json"
$payload = "$Root\app\resources\agent-payload"
if (Test-Path -LiteralPath $stamp) {
  $s = Get-Content -LiteralPath $stamp -Raw | ConvertFrom-Json
  Check "install-stamp" $true "commit=$($s.commit) payload=$($s.payload) protocol=$($s.receiverProtocol)"
  $pyRel = $s.runtime.storePython
} else {
  Check "install-stamp" $false "not found (run setup.ps1)"
  $pyRel = ""
}

$py = if ($pyRel) { Join-Path $payload $pyRel } else { "" }
if (-not (Test-Path -LiteralPath $py)) {
  $py = (Get-ChildItem -LiteralPath $payload -Filter "python*.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
}
if ($py) {
  $ver = (& $py -c "import sys;print(sys.version.split()[0])" 2>$null)
  Check "interpreter" ($ver -match '^\d+\.\d+') "$ver"
} else {
  Check "interpreter" $false "no bundled python found"
}

$cli = Get-ChildItem -LiteralPath "$payload\bin" -Filter "hermes.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
$cliName = if ($cli) { $cli.Name } else { "agent-payload\bin\hermes.exe missing" }
Check "cli-shim" ($cli -ne $null) $cliName

$cfg = if ($DataHome) { Join-Path $DataHome "config.yaml" } else { "$Root\data\config.yaml" }
if (Test-Path -LiteralPath $cfg) {
  $text = Get-Content -LiteralPath $cfg -Raw
  Check "config-loopback" ($text -match 'base_url') "config.yaml present"
  Check "config-version" ($text -match '(?m)^\s*_config_version\s*:\s*\d+') "stamped"
  Check "config-no-platform-token" (-not ($text -match '(?m)^\s*telegram:\s*$')) "no half-configured telegram block"
} else {
  Check "config-loopback" $false "$cfg missing (run setup.ps1)"
}

$exe = Get-ChildItem -LiteralPath "$Root\app" -Filter "*.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
$exeName = ""
if ($exe) { $exeName = $exe.Name }
Check "app-exe" ($exeName -ne "") $exeName

if (Test-Path -LiteralPath "$Root\skills-bundle") {
  $cnt = (Get-ChildItem -LiteralPath "$Root\skills-bundle" -Recurse -Filter "SKILL.md").Count
  Check "skills" ($cnt -gt 0) "$cnt skills"
} else {
  Check "skills" $false "skills-bundle missing"
}

# Gateway health: the desktop reaches the gateway through "gateway ensure", so this
# is the check that reproduces the "Hermes couldn't start" banner.
if (-not $SkipGateway) {
  $targetHome = if ($DataHome) { $DataHome } else { "$Root\data" }
  if ($cli) {
    $env:HERMES_HOME = $targetHome
    try {
      $out = & $cli.FullName gateway ensure --json 2>&1 | Out-String
    } catch {
      $out = ""
    }
    if ($out -match '"state"\s*:\s*"ready"') {
      $origin = if ($out -match '"api_origin"\s*:\s*"([^"]+)"') { $Matches[1] } else { "unknown endpoint" }
      Check "gateway-ensure" $true "ready at $origin"
    } else {
      Check "gateway-ensure" $false "ensure did not report ready. Run launcher\recover-gateway.ps1 -StopForeign"
      Write-Host ($out.Trim())
    }
  } else {
    Check "gateway-ensure" $false "no CLI shim to probe the gateway"
  }
}

Write-Host "Summary: $script:pass PASS / $script:fail FAIL"
if ($script:fail -gt 0) { exit 1 }
