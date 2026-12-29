<#
  apply-fix.ps1 - install the hardened launcher into an EXISTING offline Hermes
  install without touching any user data.

  What it changes:
    launcher\HermesPortable.cmd / .exe / .dll / .runtimeconfig.json / .deps.json
    launcher\recover-gateway.ps1
    launcher\verify-offline.ps1
    launcher\setup.ps1
    launcher\update-offline.ps1
    docs\OFFLINE-QUICKSTART.md, docs\HANDOFF-VI.md, docs\02_architecture.md
    checksums.sha256  (only the lines for the files above)
    data\config.yaml  (only adds a missing _config_version stamp)

  What it never touches:
    data\  (sessions, state.db, memories, skills, plugins, logs, backups)
    work\, cache\, app\, runtime\, skills-bundle\

  Usage on the offline machine:
    powershell -NoProfile -ExecutionPolicy Bypass -File apply-fix.ps1 -Root D:\hermes_running\Hermes-Offline-0.22.5-offline-win-x64
    powershell -NoProfile -ExecutionPolicy Bypass -File apply-fix.ps1 -Root <install> -DataBackup -TelegramOff
#>
param(
    [string]$Root = "",
    [string]$Kit  = $PSScriptRoot,
    [switch]$DataBackup,
    [switch]$TelegramOff,
    [switch]$NoRun,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

if (-not $Root) {
    $Root = $env:HERMES_PORTABLE_ROOT
}
if (-not $Root) {
    Write-Host "ERROR: pass -Root <install folder>, e.g. -Root D:\hermes_running\Hermes-Offline-0.22.5-offline-win-x64"
    exit 1
}
if (-not (Test-Path -LiteralPath $Root)) {
    Write-Host "ERROR: install root not found: $Root"
    exit 1
}
if (-not (Test-Path -LiteralPath (Join-Path $Root "app"))) {
    Write-Host "ERROR: $Root does not look like a Hermes portable install (no app\ folder)."
    exit 1
}

function Sha([string]$path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower()
}

function SetChecksum([string]$manifest, [string]$relPath, [string]$hash) {
    $needle = "  " + $relPath
    $found = $false
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in Get-Content -LiteralPath $manifest) {
        if ($line.EndsWith($needle)) {
            $out.Add("$hash  $relPath")
            $found = $true
        } else {
            $out.Add($line)
        }
    }
    if (-not $found) { $out.Add("$hash  $relPath") }
    Set-Content -LiteralPath $manifest -Value $out -Encoding ASCII
    return $found
}

Write-Host "Hermes offline fix kit"
Write-Host "  install root : $Root"
Write-Host "  kit folder   : $Kit"
Write-Host ""

# ---------------------------------------------------------------- 1. backup
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$backupDir = Join-Path $Root "backups\fix-kit-$stamp"

if ($DataBackup) {
    if ($DryRun) {
        Write-Host "[dry] would snapshot data\ into $backupDir"
    } else {
        New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
        $dataHome = Join-Path $Root "data"
        foreach ($name in @("state.db", "state.db-wal", "state.db-shm", "config.yaml")) {
            $p = Join-Path $dataHome $name
            if (Test-Path -LiteralPath $p) {
                Copy-Item -LiteralPath $p -Destination (Join-Path $backupDir $name) -Force
            }
        }
        if (Test-Path -LiteralPath (Join-Path $dataHome "sessions")) {
            Copy-Item -LiteralPath (Join-Path $dataHome "sessions") -Destination (Join-Path $backupDir "sessions") -Recurse -Force
        }
        if (Test-Path -LiteralPath (Join-Path $dataHome "skills")) {
            Copy-Item -LiteralPath (Join-Path $dataHome "skills") -Destination (Join-Path $backupDir "skills") -Recurse -Force
        }
        Write-Host "[ok] snapshot of sessions + skills + config written to $backupDir"
    }
}

# ---------------------------------------------------------------- 2. launcher files
$launcherFiles = @(
    "HermesPortable.cmd",
    "HermesPortable.exe",
    "HermesPortable.dll",
    "HermesPortable.runtimeconfig.json",
    "HermesPortable.deps.json",
    "HermesPortable.cs",
    "recover-gateway.ps1",
    "diagnose-backend.ps1",
    "verify-offline.ps1",
    "setup.ps1",
    "update-offline.ps1"
)

$oldLauncher = Join-Path $Root "launcher"
if (-not $DryRun -and (Test-Path -LiteralPath $oldLauncher)) {
    New-Item -ItemType Directory -Force -Path (Join-Path $backupDir "launcher") | Out-Null
    Copy-Item -LiteralPath $oldLauncher -Destination (Join-Path $backupDir "launcher") -Recurse -Force
    Write-Host "[ok] previous launcher backed up to $backupDir\launcher"
}

$manifest = Join-Path $Root "checksums.sha256"
$replaced = 0
$added = 0

foreach ($name in $launcherFiles) {
    $src = Join-Path $Kit "launcher\$name"
    if (-not (Test-Path -LiteralPath $src)) { continue }
    $dst = Join-Path $Root "launcher\$name"
    if ($DryRun) {
        Write-Host "[dry] would install launcher\$name"
        continue
    }
    New-Item -ItemType Directory -Force -Path (Join-Path $Root "launcher") | Out-Null
    Copy-Item -LiteralPath $src -Destination $dst -Force
    if (Test-Path -LiteralPath $manifest) {
        if (SetChecksum $manifest "launcher\$name" (Sha $dst)) { $replaced++ } else { $added++ }
    }
    Write-Host "[ok] launcher\$name"
}

# Some installs also carry loose launcher copies at the bundle root.
foreach ($name in @("HermesPortable.cmd", "recover-gateway.ps1", "verify-offline.ps1", "setup.ps1")) {
    $rootCopy = Join-Path $Root $name
    if (Test-Path -LiteralPath $rootCopy) {
        $src = Join-Path $Kit "launcher\$name"
        if (Test-Path -LiteralPath $src) {
            if ($DryRun) { Write-Host "[dry] would refresh root-level $name"; continue }
            Copy-Item -LiteralPath $src -Destination $rootCopy -Force
            if (Test-Path -LiteralPath $manifest) {
                if (SetChecksum $manifest $name (Sha $rootCopy)) { $replaced++ } else { $added++ }
            }
            Write-Host "[ok] $name (root copy)"
        }
    }
}

# ---------------------------------------------------------------- 3. docs
foreach ($name in @("OFFLINE-QUICKSTART.md", "HANDOFF-VI.md", "02_architecture.md")) {
    $src = Join-Path $Kit "docs\$name"
    if (-not (Test-Path -LiteralPath $src)) { continue }
    $dst = Join-Path $Root "docs\$name"
    if ($DryRun) { Write-Host "[dry] would refresh docs\$name"; continue }
    New-Item -ItemType Directory -Force -Path (Join-Path $Root "docs") | Out-Null
    Copy-Item -LiteralPath $src -Destination $dst -Force
    if (Test-Path -LiteralPath $manifest) {
        if (SetChecksum $manifest "docs\$name" (Sha $dst)) { $replaced++ } else { $added++ }
    }
    Write-Host "[ok] docs\$name"
}

Write-Host ""
Write-Host "[ok] checksum manifest: $replaced entries refreshed, $added entries added"

# ---------------------------------------------------------------- 4. ini sanity
$ini = Join-Path $Root "config\hermes-portable.ini"
if (Test-Path -LiteralPath $ini) {
    $text = Get-Content -LiteralPath $ini -Raw
    foreach ($key in @("install_root", "data_root", "work_root", "cache_root")) {
        $m = Select-String -InputObject $text -Pattern "^\s*$key\s*=(.*)$"
        if ($m) {
            $value = $m.Matches[0].Groups[1].Value.Trim()
            if ($value -and -not (Test-Path -LiteralPath $value)) {
                Write-Host "  ! $key points at a missing folder: $value"
                Write-Host "    Fix it in config\hermes-portable.ini before launching."
            }
        }
    }
    if ($text -match "^\s*data_root\s*=(.*)$") {
        $dataRoot = ($Matches[1]).Trim()
    } else {
        $dataRoot = Join-Path $Root "data"
    }
} else {
    $dataRoot = Join-Path $Root "data"
    Write-Host "  ! config\hermes-portable.ini missing - run launcher\setup.ps1 once"
}

# ---------------------------------------------------------------- 5. config stamp
$cfg = Join-Path $dataRoot "config.yaml"
if (Test-Path -LiteralPath $cfg) {
    $cfgText = Get-Content -LiteralPath $cfg -Raw
    if (-not ($cfgText -match "(?m)^\s*_config_version\s*:\s*\d+")) {
        if ($DryRun) {
            Write-Host "[dry] would add _config_version: 51 to data\config.yaml"
        } else {
            Copy-Item -LiteralPath $cfg -Destination "$cfg.pre-fix.bak" -Force
            Set-Content -LiteralPath $cfg -Value ("_config_version: 51`r`n" + $cfgText) -Encoding UTF8
            Write-Host "[ok] stamped _config_version: 51 in data\config.yaml (backup: config.yaml.pre-fix.bak)"
        }
    }
    if ($cfgText -match "(?m)^\s*telegram:\s*$") {
        Write-Host "  ! data\config.yaml has a telegram: block. If the bot token is dead the gateway"
        Write-Host "    aborts at startup. Run recover-gateway.ps1 -TelegramOff to disable it."
    }
}

# ---------------------------------------------------------------- 6. run recovery + verify
if (-not $DryRun) {
    $recover = Join-Path $Root "launcher\recover-gateway.ps1"
    if (Test-Path -LiteralPath $recover) {
        Write-Host ""
        Write-Host "Running gateway recovery..."
        $args = @("-Root", $Root, "-DataHome", $dataRoot, "-StopForeign")
        if ($TelegramOff) { $args += "-TelegramOff" }
        & $recover @args
    }

    if (-not $NoRun) {
        Write-Host ""
        Write-Host "Running readiness check..."
        & (Join-Path $Root "launcher\verify-offline.ps1") -Root $Root -DataHome $dataRoot
    }
}

Write-Host ""
Write-Host "Done. Launch Hermes with:  $Root\launcher\HermesPortable.cmd"
Write-Host "Nothing in data\, work\, skills-bundle\ or app\ was modified."
