<#
.SYNOPSIS
  Single turnkey command for Ryvo firmware, signed OTA bundle, APK/AAB, provisioning, and QR card.

.EXAMPLES
  # Generate & open the A7 QR card for an already-flashed unclaimed ESP32 (no erase/flash):
  .\tools\ryvo_all.ps1 -Mode card -Port COM5

  # Same, when the 8-LED strip is not wired yet (marks card PENDING instead of PASSED):
  .\tools\ryvo_all.ps1 -Mode card -Port COM5 -PendingLed

  # Build firmware + signed OTA bundle + signed APK + signed AAB + run tests:
  .\tools\ryvo_all.ps1 -Mode build

  # Full guarded erase/flash/backup/LED-test/QR-card for a board:
  .\tools\ryvo_all.ps1 -Mode provision -Port COM5

  # Everything end-to-end (build all artifacts + provision connected board + open card):
  .\tools\ryvo_all.ps1 -Mode all -Port COM5
#>
param(
    [ValidateSet("card", "provision", "build", "all")]
    [string]$Mode = "",

    [string]$Port = "",
    [string]$Key = "",
    [string]$OutCards = "D:\RyvoCards",
    [string]$BackupDir = "D:\RyvoBackups",
    [string]$ReleaseDir = "D:\RyvoReleases",
    [switch]$PendingLed,
    [switch]$SkipLedTest,
    [switch]$SkipTests,
    [switch]$NoOpen
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$Py = Join-Path $RepoRoot ".venv\Scripts\python.exe"
$PubKey = Join-Path $RepoRoot "firmware\keys\ryvo-release-pub.pem"
$PubYaml = Join-Path $RepoRoot "firmware\nodes\ryvo-room1-public.yaml"
$BuildDir = Join-Path $RepoRoot "firmware\nodes\.esphome\build\ryvo-room1\.pioenvs\ryvo-room1"
$SecretsYaml = Join-Path $RepoRoot "firmware\nodes\secrets.yaml"

if (-not $Mode) {
    $Mode = if ($Port) { "card" } else { "build" }
}
if (-not $Key) {
    $Key = if ($env:RYVO_SIGNING_KEY_FILE) { $env:RYVO_SIGNING_KEY_FILE } else { "D:\Development\Ryvo-signing\ryvo-release-key.pem" }
}
if (-not (Test-Path $Py)) {
    throw "Python venv not found at $Py"
}

$PubSpec = Get-Content (Join-Path $RepoRoot "app\pubspec.yaml") -Raw
$FwYaml = Get-Content $PubYaml -Raw
$AppVer = if ($PubSpec -match '(?m)^version:\s*(\S+)') { $Matches[1] } else { "unknown" }
$FwVer = if ($FwYaml -match '(?m)^\s*ryvo_project_version:\s*"([^"]+)"') { $Matches[1] } else { "1.1.0" }

Write-Host "=== RYVO ALL-IN-ONE (Mode=$Mode, App=$AppVer, Fw=$FwVer) ===" -ForegroundColor Yellow

if ($Mode -in @("build", "all")) {
    if (-not $SkipTests) {
        Write-Host "[1/4] Running firmware & tool tests..." -ForegroundColor Cyan
        Push-Location $RepoRoot
        try {
            node june/test_pairing_firmware.mjs; if ($LASTEXITCODE -ne 0) { throw "test_pairing_firmware failed" }
            node june/test_firmware_config.mjs; if ($LASTEXITCODE -ne 0) { throw "test_firmware_config failed" }
            node june/test_entity_contract.mjs; if ($LASTEXITCODE -ne 0) { throw "test_entity_contract failed" }
            & $Py tools/test_make_release.py; if ($LASTEXITCODE -ne 0) { throw "test_make_release failed" }
            & $Py tools/test_factory_provision.py; if ($LASTEXITCODE -ne 0) { throw "test_factory_provision failed" }
        } finally {
            Pop-Location
        }
    }

    Write-Host "[2/4] Compiling public paired firmware ($FwVer)..." -ForegroundColor Cyan
    Push-Location $RepoRoot
    try {
        & $Py -m esphome compile $PubYaml
        if ($LASTEXITCODE -ne 0) { throw "ESPHome compile failed" }
    } finally {
        Pop-Location
    }

    Write-Host "[3/4] Creating signed & verified OTA bundle in $ReleaseDir\$FwVer..." -ForegroundColor Cyan
    $RelOut = Join-Path $ReleaseDir $FwVer
    $RelArgs = @(
        (Join-Path $RepoRoot "tools\make_release.py"),
        "--artifact", (Join-Path $BuildDir "firmware.ota.bin"),
        "--out-name", "ryvo-room1.ota.bin",
        "--version", $FwVer,
        "--name", "Ryvo Room 1",
        "--project-name", "ryvo.room1",
        "--proto-ver", "1",
        "--min-app-ver", "1.1.0",
        "--key", $Key,
        "--pub-key", $PubKey,
        "--out", $RelOut,
        "--release-url", "https://github.com/iamaritrasaha/ryvo/releases/tag/v$FwVer"
    )
    if (Test-Path $SecretsYaml) {
        $RelArgs += @("--check-no-secrets-from", $SecretsYaml)
    }
    & $Py @RelArgs
    if ($LASTEXITCODE -ne 0) { throw "make_release failed" }

    Write-Host "[4/4] Analyzing, testing, and building signed APK + AAB ($AppVer)..." -ForegroundColor Cyan
    Push-Location (Join-Path $RepoRoot "app")
    try {
        if (-not $SkipTests) {
            flutter analyze --no-pub; if ($LASTEXITCODE -ne 0) { throw "flutter analyze failed" }
            flutter test --no-pub; if ($LASTEXITCODE -ne 0) { throw "flutter test failed" }
        }
        flutter build apk --release --no-pub; if ($LASTEXITCODE -ne 0) { throw "APK build failed" }
        flutter build appbundle --release --no-pub; if ($LASTEXITCODE -ne 0) { throw "AAB build failed" }
    } finally {
        Pop-Location
    }

    Write-Host ""
    Write-Host "BUILD READY:" -ForegroundColor Green
    Write-Host "  OTA bundle : $RelOut (manifest.json + ryvo-room1.ota.bin)"
    Write-Host "  Signed APK : $(Join-Path $RepoRoot 'app\build\app\outputs\flutter-apk\app-release.apk')"
    Write-Host "  Signed AAB : $(Join-Path $RepoRoot 'app\build\app\outputs\bundle\release\app-release.aab')"
    Write-Host "  Store kit  : $(Join-Path $RepoRoot 'store\LISTING.md')"
}

if ($Mode -eq "card") {
    if (-not $Port) { throw "-Port is required for -Mode card (e.g. -Port COM5)" }
    $StartedAt = Get-Date
    $CardArgs = @(
        (Join-Path $RepoRoot "tools\ryvo_card.py"),
        "--port", $Port,
        "--out-dir", $OutCards,
        "--fw-version", $FwVer
    )
    if ($PendingLed) { $CardArgs += "--pending-led" }
    if ($SkipLedTest) { $CardArgs += "--skip-led-test" }
    & $Py @CardArgs
    if ($LASTEXITCODE -ne 0) { throw "ryvo_card failed" }
    if (-not $NoOpen -and (Test-Path $OutCards)) {
        $Latest = Get-ChildItem -Path $OutCards -Filter "ryvo-card-*.html" |
            Where-Object { $_.LastWriteTime -ge $StartedAt.AddSeconds(-2) } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
        if ($Latest) { Start-Process $Latest.FullName }
    }
}

if ($Mode -in @("provision", "all")) {
    if (-not $Port) { throw "-Port is required for -Mode $Mode (e.g. -Port COM5)" }
    if (-not (Test-Path $Key)) { throw "Signing key not found at $Key (pass -Key or set RYVO_SIGNING_KEY_FILE)" }
    New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
    New-Item -ItemType Directory -Force -Path $OutCards | Out-Null
    $Stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $BakOut = Join-Path $BackupDir "ryvo-backup-$Stamp.bin"
    $StartedAt = Get-Date

    $ProvArgs = @(
        (Join-Path $RepoRoot "tools\factory_provision.py"),
        "--port", $Port,
        "--build-dir", $BuildDir,
        "--key", $Key,
        "--pub-key", $PubKey,
        "--backup-out", $BakOut,
        "--out-dir", $OutCards,
        "--execute"
    )
    & $Py @ProvArgs
    if ($LASTEXITCODE -ne 0) { throw "factory_provision failed" }
    if (-not $NoOpen -and (Test-Path $OutCards)) {
        $Latest = Get-ChildItem -Path $OutCards -Filter "ryvo-card-*.html" |
            Where-Object { $_.LastWriteTime -ge $StartedAt.AddSeconds(-2) } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1
        if ($Latest) { Start-Process $Latest.FullName }
    }
}
