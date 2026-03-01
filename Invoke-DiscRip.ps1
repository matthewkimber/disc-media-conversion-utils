<#
.SYNOPSIS
    Rips all titles from an optical disc using MakeMKV, then ejects the disc.

.DESCRIPTION
    Triggered automatically on disc insert (via Task Scheduler on Windows or launchd on macOS).
    Reads the disc title, rips all qualifying titles to MKV files, and ejects the disc.
    Encoding is handled separately by Invoke-DiscEncode.ps1, which runs concurrently.

    Compatible with Windows (PowerShell 5.1+) and macOS (PowerShell 7+).

.PARAMETER discdrive
    Disc identifier.
      Windows : Drive letter, e.g. "E:"
      macOS   : Device path, e.g. "/dev/disk2", or disc index, e.g. "0"

.PARAMETER outputfolder
    Root folder for all output. A "MKV\<DiscTitle>" subfolder is created automatically.

.PARAMETER minlength
    Minimum title length in seconds. Titles shorter than this are skipped.
    Default: 1800 (30 minutes). Use 600 for TV episodes.

.PARAMETER makemkv
    Path to makemkvcon. Defaults are platform-specific:
      Windows : C:\Program Files (x86)\MakeMKV\makemkvcon.exe
      macOS   : /Applications/MakeMKV.app/Contents/MacOS/makemkvcon
                (falls back to Homebrew locations if the app bundle is not found)

.PARAMETER logfile
    Path to log file. Default: <outputfolder>\rip.log

.EXAMPLE
    # Windows — standard movie rip
    .\Invoke-DiscRip.ps1 --discdrive "E:" --outputfolder "F:\Rips"

.EXAMPLE
    # Windows — TV episodes (shorter titles)
    .\Invoke-DiscRip.ps1 --discdrive "E:" --outputfolder "F:\Rips" --minlength 600

.EXAMPLE
    # macOS — rip using device path
    pwsh -File ./Invoke-DiscRip.ps1 --discdrive "/dev/disk2" --outputfolder "/Volumes/Media/Rips"

.EXAMPLE
    # macOS — rip using disc index (first optical drive)
    pwsh -File ./Invoke-DiscRip.ps1 --discdrive "0" --outputfolder "/Volumes/Media/Rips"
#>
param (
    [string]$discdrive,
    [string]$outputfolder,
    [int]$minlength  = 1800,
    [string]$makemkv = "",
    [string]$logfile = "",
    [switch]$help
)

# ── Platform detection ─────────────────────────────────────────────────────────
# $IsWindows is automatic in PS7+; undefined ($null) in PS5.1 which is Windows-only.
$onWindows = $IsWindows -ne $false   # $null -ne $false → true (PS5.1 Windows)
$onMacOS   = $IsMacOS  -eq $true

# ── Help ───────────────────────────────────────────────────────────────────────
if ($help) {
    Get-Help $MyInvocation.MyCommand.Path -Detailed
    exit 0
}

# ── Validation ─────────────────────────────────────────────────────────────────
$argErrors = @()
if (-not $discdrive)    { $argErrors += "Missing required argument: --discdrive" }
if (-not $outputfolder) { $argErrors += "Missing required argument: --outputfolder" }
if ($argErrors.Count -gt 0) {
    $argErrors | ForEach-Object { Write-Host "ERROR: $_" -ForegroundColor Red }
    Write-Host "`nUsage: .\Invoke-DiscRip.ps1 --discdrive <drive> --outputfolder <path>"
    Write-Host "Run with --help for full usage information."
    exit 1
}

# ── Platform-specific defaults ─────────────────────────────────────────────────
if (-not $makemkv) {
    if ($onWindows) {
        $makemkv = "C:\Program Files (x86)\MakeMKV\makemkvcon.exe"
    } elseif ($onMacOS) {
        $candidates = @(
            "/Applications/MakeMKV.app/Contents/MacOS/makemkvcon",
            "/usr/local/bin/makemkvcon",
            "/opt/homebrew/bin/makemkvcon"
        )
        $found = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
        $makemkv = if ($found) { $found } else { $candidates[0] }
    } else {
        $makemkv = "makemkvcon"   # Linux / other: expect in PATH
    }
}

if (-not (Test-Path $makemkv -ErrorAction SilentlyContinue)) {
    Write-Host "ERROR: makemkvcon not found at: $makemkv" -ForegroundColor Red
    Write-Host "Install MakeMKV or use --makemkv to specify the correct path."
    exit 1
}

# ── Paths ──────────────────────────────────────────────────────────────────────
$outputMKV = Join-Path $outputfolder "MKV"
if (-not $logfile) { $logfile = Join-Path $outputfolder "rip.log" }

# ── Logging ────────────────────────────────────────────────────────────────────
function Write-Log {
    param([string]$msg, [string]$level = "INFO")
    $ts    = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $entry = "$ts  [$level]  $msg"
    $color = switch ($level) {
        "ERROR" { "Red" }
        "WARN"  { "Yellow" }
        "OK"    { "Green" }
        default { "White" }
    }
    Write-Host $entry -ForegroundColor $color
    New-Item -ItemType Directory -Force -Path (Split-Path $logfile -Parent) | Out-Null
    $entry | Out-File -FilePath $logfile -Append -Encoding utf8
}

# ── Drive resolution ───────────────────────────────────────────────────────────
# Resolves --discdrive to a MakeMKV disc index and the raw device string.
# Uses `makemkvcon --robot info all` which works identically on Windows and macOS.
# DRV line format: DRV:index,visible,enabled,flags,"drive_name","device_id"
#   Windows device_id example : "E:"
#   macOS device_id example   : "/dev/disk2"
function Resolve-Drive {
    param([string]$driveSpec)

    # Bare integer → use directly as disc index; still enumerate to get device string.
    $targetIndex = if ($driveSpec -match '^\d+$') { [int]$driveSpec } else { $null }

    $normalizedSpec = $driveSpec.TrimEnd('\', '/')

    # On macOS, /dev/disk2 and /dev/rdisk2 refer to the same drive — accept both.
    $altSpec = $null
    if ($normalizedSpec -match '^/dev/rdisk(\d+)$') { $altSpec = "/dev/disk$($Matches[1])" }
    elseif ($normalizedSpec -match '^/dev/disk(\d+)$') { $altSpec = "/dev/rdisk$($Matches[1])" }

    $info = & $makemkv --robot info all 2>&1

    foreach ($line in $info) {
        if ($line -match '^DRV:(\d+),\d+,\d+,\d+,"[^"]*","([^"]*)"') {
            $idx    = [int]$Matches[1]
            $device = $Matches[2].TrimEnd('\', '/')

            $matched = ($null -ne $targetIndex -and $idx -eq $targetIndex) -or
                       ($null -eq $targetIndex -and (
                           $device -ieq $normalizedSpec -or
                           ($null -ne $altSpec -and $device -ieq $altSpec)
                       ))

            if ($matched) {
                return @{ Index = $idx; Device = $device }
            }
        }
    }

    return $null
}

# ── Disc ejection ──────────────────────────────────────────────────────────────
function Invoke-EjectDisc {
    param([string]$driveSpec, [string]$resolvedDevice)

    if ($onWindows) {
        # Prefer the resolved device; fall back to the user-supplied spec.
        $letter = if ($resolvedDevice -match '^([A-Za-z]:)') { $Matches[1].ToUpper() }
                  elseif ($driveSpec -match '^([A-Za-z]:)') { $Matches[1].ToUpper() }
                  else { $driveSpec }
        try {
            (New-Object -ComObject Shell.Application).Namespace(17).ParseName($letter).InvokeVerb("Eject")
        } catch {
            Write-Log "Eject via Shell.Application failed: $_" "WARN"
        }
    } elseif ($onMacOS) {
        $device = if ($resolvedDevice -match '^/dev/') { $resolvedDevice }
                  elseif ($driveSpec -match '^/dev/') { $driveSpec }
                  else { $null }

        if ($device) {
            & diskutil eject $device 2>&1 | Out-Null
        } else {
            & drutil eject 2>&1 | Out-Null
        }
    }
}

# ── Setup ──────────────────────────────────────────────────────────────────────
New-Item -ItemType Directory -Force -Path $outputMKV | Out-Null

Write-Log "========================================"
Write-Log "Invoke-DiscRip starting"
Write-Log "  Platform     : $(if ($onWindows) { 'Windows' } elseif ($onMacOS) { 'macOS' } else { 'Other' })"
Write-Log "  Disc         : $discdrive"
Write-Log "  Output root  : $outputfolder"
Write-Log "  Min length   : $minlength seconds"
Write-Log "========================================"

# ── Resolve disc ───────────────────────────────────────────────────────────────
Write-Log "Resolving disc index via makemkvcon..."
$drive = Resolve-Drive -driveSpec $discdrive

if ($null -eq $drive) {
    Write-Log "Could not find a disc matching '$discdrive'." "ERROR"
    Write-Log "Ensure the drive is connected and a disc is inserted, then check --discdrive." "ERROR"
    exit 1
}

$discIndex     = $drive.Index
$resolvedDevice = $drive.Device
Write-Log "Found disc:$discIndex (device: $resolvedDevice)"

# ── Read disc title ────────────────────────────────────────────────────────────
Write-Log "Reading disc metadata..."
$infoOutput = & $makemkv --robot info disc:$discIndex 2>&1
$titleLine  = $infoOutput | Where-Object { $_ -match '^CINFO:2,0,' } | Select-Object -First 1
$discTitle  = if ($titleLine -match '"(.+)"') { $Matches[1] } else { "DISC_$(Get-Date -Format 'yyyyMMdd_HHmmss')" }
$discTitle  = $discTitle -replace '[\\/:*?"<>|]', '_'

Write-Log "Disc title: $discTitle"

$ripMKV = Join-Path $outputMKV $discTitle
New-Item -ItemType Directory -Force -Path $ripMKV | Out-Null

# ── MakeMKV rip ────────────────────────────────────────────────────────────────
Write-Log "Starting rip from disc:$discIndex to: $ripMKV"
& $makemkv mkv disc:$discIndex all $ripMKV --minlength=$minlength --noscan

if ($LASTEXITCODE -ne 0) {
    Write-Log "MakeMKV failed with exit code $LASTEXITCODE" "ERROR"
    Write-Log "Ejecting disc and aborting."
    Invoke-EjectDisc -driveSpec $discdrive -resolvedDevice $resolvedDevice
    exit 1
}

Write-Log "Rip complete." "OK"

# ── Eject ──────────────────────────────────────────────────────────────────────
Write-Log "Ejecting disc ($resolvedDevice)..."
Invoke-EjectDisc -driveSpec $discdrive -resolvedDevice $resolvedDevice
Write-Log "Drive is free. Insert next disc." "OK"
Write-Log "========================================"
