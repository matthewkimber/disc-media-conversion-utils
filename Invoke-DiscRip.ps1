# Invoke-DiscRip.ps1
# Usage: .\Invoke-DiscRip.ps1 --discdrive "E:" --outputfolder "F:\Rips" [OPTIONS]
#
# Required:
#   --discdrive     <letter>    Optical drive letter (e.g. E:)
#   --outputfolder  <path>      Root folder for output (MKV and MP4 subfolders created automatically)
#
# Optional:
#   --quality       <number>    HandBrake RF quality (default: 18, lower = better)
#   --preset        <name>      HandBrake preset name (default: "Super HQ 1080p30 Surround")
#   --minlength     <seconds>   MakeMKV minimum title length in seconds (default: 1800)
#   --makemkv       <path>      Path to makemkvcon.exe (default: "C:\Program Files (x86)\MakeMKV\makemkvcon.exe")
#   --handbrake     <path>      Path to HandBrakeCLI.exe (default: "C:\Tools\HandBrakeCLI.exe")
#   --logfile       <path>      Path to log file (default: <outputfolder>\rip.log)
#   --keepmkv                   Keep MKV files after encoding (default: deleted after successful encode)
#   --mkv-only                  Skip HandBrake encoding entirely, just rip and eject
#   --help                      Show this help message

param (
    [string]$discdrive,
    [string]$outputfolder,
    [int]$quality      = 18,
    [string]$preset    = "Super HQ 1080p30 Surround",
    [int]$minlength    = 1800,
    [string]$makemkv   = "C:\Program Files (x86)\MakeMKV\makemkvcon.exe",
    [string]$handbrake = "C:\Tools\HandBrakeCLI.exe",
    [string]$logfile   = "",
    [switch]$keepmkv,
    [switch]$mkvonly,
    [switch]$help
)

# ── Help ───────────────────────────────────────────────────────────────────────
if ($help) {
    Get-Help $MyInvocation.MyCommand.Path -Detailed
    exit 0
}

# ── Validation ─────────────────────────────────────────────────────────────────
$errors = @()

if (-not $discdrive) {
    $errors += "Missing required argument: --discdrive"
}
if (-not $outputfolder) {
    $errors += "Missing required argument: --outputfolder"
}
if ($errors.Count -gt 0) {
    $errors | ForEach-Object { Write-Host "ERROR: $_" -ForegroundColor Red }
    Write-Host "`nUsage: .\RipDisc.ps1 --discdrive `"E:`" --outputfolder `"F:\Rips`""
    Write-Host "Run with --help for full usage information."
    exit 1
}

if (-not (Test-Path $makemkv)) {
    Write-Host "ERROR: makemkvcon.exe not found at: $makemkv" -ForegroundColor Red
    Write-Host "Use --makemkv to specify the correct path."
    exit 1
}

if (-not $mkvonly -and -not (Test-Path $handbrake)) {
    Write-Host "ERROR: HandBrakeCLI.exe not found at: $handbrake" -ForegroundColor Red
    Write-Host "Use --handbrake to specify the correct path, or use --mkv-only to skip encoding."
    exit 1
}

# Normalize drive letter
$discdrive = $discdrive.TrimEnd('\') 
if ($discdrive -notmatch '^[A-Za-z]:$') {
    Write-Host "ERROR: --discdrive must be a drive letter like E: or e:" -ForegroundColor Red
    exit 1
}

# ── Paths ──────────────────────────────────────────────────────────────────────
$outputMKV = Join-Path $outputfolder "MKV"
$outputMP4 = Join-Path $outputfolder "MP4"
if (-not $logfile) { $logfile = Join-Path $outputfolder "rip.log" }

# Get MakeMKV drive index from drive letter
$driveLetter = $discdrive.TrimEnd(':').ToUpper()
$driveIndex  = (Get-PSDrive -PSProvider FileSystem | 
                Where-Object { $_.Root -match "^${driveLetter}:\\" } | 
                Select-Object -First 1)

# Fall back to positional index if WMI lookup fails
$driveId = 0
$allOptical = Get-WmiObject Win32_CDROMDrive | Select-Object -ExpandProperty Drive
for ($i = 0; $i -lt $allOptical.Count; $i++) {
    if ($allOptical[$i] -match "^${driveLetter}:") {
        $driveId = $i
        break
    }
}

# ── Logging ────────────────────────────────────────────────────────────────────
function Log {
    param([string]$msg, [string]$level = "INFO")
    $ts     = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $entry  = "$ts  [$level]  $msg"
    $color  = switch ($level) {
        "ERROR" { "Red" }
        "WARN"  { "Yellow" }
        "OK"    { "Green" }
        default { "White" }
    }
    Write-Host $entry -ForegroundColor $color
    $entry | Out-File -FilePath $logfile -Append -Encoding utf8
}

# ── Setup ──────────────────────────────────────────────────────────────────────
New-Item -ItemType Directory -Force -Path $outputMKV | Out-Null
New-Item -ItemType Directory -Force -Path $outputMP4 | Out-Null

Log "========================================"
Log "RipDisc starting"
Log "  Disc drive   : $discdrive (index $driveId)"
Log "  Output root  : $outputfolder"
Log "  Quality (RF) : $quality"
Log "  Min length   : $minlength seconds"
Log "  MKV only     : $mkvonly"
Log "  Keep MKV     : $keepmkv"
Log "========================================"

# ── Get disc title for subfolder naming ────────────────────────────────────────
Log "Reading disc info..."
$infoOutput = & $makemkv --robot info disc:$driveId 2>&1
$titleLine  = $infoOutput | Where-Object { $_ -match '^CINFO:2,0,' } | Select-Object -First 1
$discTitle  = if ($titleLine -match '"(.+)"') { $matches[1] } else { "DISC_$(Get-Date -Format 'yyyyMMdd_HHmmss')" }
$discTitle  = $discTitle -replace '[\\/:*?"<>|]', '_'   # Sanitize for filesystem

Log "Disc title: $discTitle"

$ripMKV = Join-Path $outputMKV $discTitle
$ripMP4 = Join-Path $outputMP4 $discTitle
New-Item -ItemType Directory -Force -Path $ripMKV | Out-Null
if (-not $mkvonly) { New-Item -ItemType Directory -Force -Path $ripMP4 | Out-Null }

# ── MakeMKV rip ────────────────────────────────────────────────────────────────
Log "MakeMKV: Starting rip from disc:$driveId..."
& $makemkv mkv disc:$driveId all $ripMKV --minlength=$minlength --noscan

if ($LASTEXITCODE -ne 0) {
    Log "MakeMKV failed with exit code $LASTEXITCODE" "ERROR"
    Log "Ejecting disc and aborting."
    (New-Object -ComObject Shell.Application).Namespace(17).ParseName($discdrive).InvokeVerb("Eject")
    exit 1
}

Log "MakeMKV rip complete." "OK"

# ── Eject disc ─────────────────────────────────────────────────────────────────
Log "Ejecting disc ($discdrive)..."
(New-Object -ComObject Shell.Application).Namespace(17).ParseName($discdrive).InvokeVerb("Eject")

if ($mkvonly) {
    Log "MKV-only mode — skipping HandBrake. Done." "OK"
    exit 0
}

# ── HandBrake encode ───────────────────────────────────────────────────────────
$mkvFiles = Get-ChildItem -Path $ripMKV -Filter "*.mkv" | Sort-Object Name

if ($mkvFiles.Count -eq 0) {
    Log "No MKV files found in $ripMKV — nothing to encode." "WARN"
    exit 0
}

Log "HandBrake: Found $($mkvFiles.Count) file(s) to encode."

foreach ($mkv in $mkvFiles) {
    $mp4Name = [System.IO.Path]::GetFileNameWithoutExtension($mkv.Name) + ".mp4"
    $mp4Path = Join-Path $ripMP4 $mp4Name

    if (Test-Path $mp4Path) {
        Log "Skipping $($mkv.Name) — MP4 already exists." "WARN"
        continue
    }

    Log "Encoding: $($mkv.Name) -> $mp4Name"
    & $handbrake `
        --input  "$($mkv.FullName)" `
        --output "$mp4Path" `
        --preset "$preset" `
        --encoder x265 `
        --quality $quality `
        --aencoder copy `
        --subtitle scan `
        --subtitle-burned

    if ($LASTEXITCODE -eq 0) {
        Log "Encoded: $mp4Name" "OK"
        if (-not $keepmkv) {
            Remove-Item $mkv.FullName -Force
            Log "Deleted source MKV: $($mkv.Name)"
        }
    } else {
        Log "HandBrake failed on $($mkv.Name) — exit code $LASTEXITCODE" "ERROR"
    }
}

Log "========================================"
Log "Pipeline complete for: $discTitle" "OK"
Log "========================================"