<#
.SYNOPSIS
    Watches the MKV output folder and encodes new files to MP4 using HandBrake.

.DESCRIPTION
    Start this once before inserting any discs and leave it running for the session.
    It polls the MKV folder, waits for each file to finish being written, then encodes
    it to MP4. Runs concurrently with Invoke-DiscRip.ps1 so the optical drive is never
    idle waiting for a slow encode to finish.

    Compatible with Windows (PowerShell 5.1+) and macOS (PowerShell 7+).

.PARAMETER outputfolder
    Root folder — the same path passed to Invoke-DiscRip.ps1.
    MKV files are expected under <outputfolder>\MKV\; MP4s are written to <outputfolder>\MP4\.

.PARAMETER quality
    HandBrake constant quality (RF) value. Lower = better quality, larger file.
    Default: 18. Typical range: 16–24.

.PARAMETER preset
    HandBrake preset name. Default: "Super HQ 1080p30 Surround".

.PARAMETER handbrake
    Path to HandBrakeCLI. Defaults are platform-specific:
      Windows : C:\Tools\HandBrakeCLI.exe
      macOS   : /usr/local/bin/HandBrakeCLI
                (also checks /opt/homebrew/bin/HandBrakeCLI for Apple Silicon Macs)

.PARAMETER logfile
    Path to log file. Default: <outputfolder>\encode.log

.PARAMETER keepmkv
    If set, source MKV files are kept after a successful encode.
    By default they are deleted to free disk space.

.PARAMETER pollseconds
    How often (in seconds) to check for new MKV files. Default: 30.

.EXAMPLE
    # Windows — standard session
    .\Invoke-DiscEncode.ps1 --outputfolder "F:\Rips"

.EXAMPLE
    # Windows — higher quality, keep source MKVs
    .\Invoke-DiscEncode.ps1 --outputfolder "F:\Rips" --quality 16 --keepmkv

.EXAMPLE
    # macOS
    pwsh -File ./Invoke-DiscEncode.ps1 --outputfolder "/Volumes/Media/Rips"
#>
param (
    [string]$outputfolder,
    [int]$quality       = 18,
    [string]$preset     = "Super HQ 1080p30 Surround",
    [string]$handbrake  = "",
    [string]$logfile    = "",
    [switch]$keepmkv,
    [int]$pollseconds   = 30,
    [switch]$help
)

# ── Platform detection ─────────────────────────────────────────────────────────
$onWindows = $IsWindows -ne $false
$onMacOS   = $IsMacOS  -eq $true

# ── Help ───────────────────────────────────────────────────────────────────────
if ($help) {
    Get-Help $MyInvocation.MyCommand.Path -Detailed
    exit 0
}

# ── Validation ─────────────────────────────────────────────────────────────────
if (-not $outputfolder) {
    Write-Host "ERROR: Missing required argument: --outputfolder" -ForegroundColor Red
    Write-Host "`nUsage: .\Invoke-DiscEncode.ps1 --outputfolder <path>"
    Write-Host "Run with --help for full usage information."
    exit 1
}

# ── Platform-specific defaults ─────────────────────────────────────────────────
if (-not $handbrake) {
    if ($onWindows) {
        $handbrake = "C:\Tools\HandBrakeCLI.exe"
    } elseif ($onMacOS) {
        $candidates = @(
            "/usr/local/bin/HandBrakeCLI",
            "/opt/homebrew/bin/HandBrakeCLI"
        )
        $found = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
        $handbrake = if ($found) { $found } else { $candidates[0] }
    } else {
        $handbrake = "HandBrakeCLI"   # Linux / other: expect in PATH
    }
}

if (-not (Test-Path $handbrake -ErrorAction SilentlyContinue)) {
    Write-Host "ERROR: HandBrakeCLI not found at: $handbrake" -ForegroundColor Red
    Write-Host "Install HandBrake CLI or use --handbrake to specify the correct path."
    exit 1
}

# ── Paths ──────────────────────────────────────────────────────────────────────
$mkvRoot = Join-Path $outputfolder "MKV"
$mp4Root = Join-Path $outputfolder "MP4"
if (-not $logfile) { $logfile = Join-Path $outputfolder "encode.log" }

New-Item -ItemType Directory -Force -Path $mp4Root | Out-Null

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
    $entry | Out-File -FilePath $logfile -Append -Encoding utf8
}

# ── File stability check ───────────────────────────────────────────────────────
# Returns $true if the file exists, is non-empty, and its size did not change
# over a 5-second window. Prevents encoding a file MakeMKV is still writing.
function Test-FileStable {
    param([System.IO.FileInfo]$file)
    $size1 = $file.Length
    Start-Sleep -Seconds 5
    $file.Refresh()
    return ($file.Length -eq $size1 -and $file.Length -gt 0)
}

# ── Startup banner ─────────────────────────────────────────────────────────────
Write-Log "========================================"
Write-Log "Invoke-DiscEncode starting"
Write-Log "  Platform     : $(if ($onWindows) { 'Windows' } elseif ($onMacOS) { 'macOS' } else { 'Other' })"
Write-Log "  Watch folder : $mkvRoot"
Write-Log "  Output root  : $mp4Root"
Write-Log "  Quality (RF) : $quality"
Write-Log "  Preset       : $preset"
Write-Log "  Keep MKV     : $keepmkv"
Write-Log "  Poll interval: ${pollseconds}s"
Write-Log "========================================"

# Track encoded files so we don't re-process them on each poll.
# Successful encodes are added here; failures are left out so they are retried.
$processed = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase
)

# ── Main loop ──────────────────────────────────────────────────────────────────
while ($true) {
    if (-not (Test-Path $mkvRoot)) {
        Write-Log "MKV folder not found yet: $mkvRoot — waiting..." "WARN"
        Start-Sleep -Seconds $pollseconds
        continue
    }

    $mkvFiles = Get-ChildItem -Path $mkvRoot -Filter "*.mkv" -Recurse -ErrorAction SilentlyContinue |
                Sort-Object FullName

    foreach ($mkv in $mkvFiles) {
        if ($processed.Contains($mkv.FullName)) { continue }

        # Mirror the relative path under MKV root into the MP4 root.
        # e.g. MKV\THE_DARK_KNIGHT\title_00001.mkv → MP4\THE_DARK_KNIGHT\title_00001.mp4
        $relativePath = $mkv.FullName.Substring($mkvRoot.Length).TrimStart([char]'\', [char]'/')
        $mp4RelPath   = [System.IO.Path]::ChangeExtension($relativePath, '.mp4')
        $mp4Path      = Join-Path $mp4Root $mp4RelPath

        if (Test-Path $mp4Path) {
            Write-Log "Already encoded, skipping: $relativePath" "WARN"
            [void]$processed.Add($mkv.FullName)
            continue
        }

        # Skip files still being written by MakeMKV.
        if (-not (Test-FileStable -file $mkv)) {
            Write-Log "File still being written, will retry: $($mkv.Name)" "WARN"
            continue
        }

        # Ensure the output subdirectory exists.
        $mp4Dir = Split-Path $mp4Path -Parent
        New-Item -ItemType Directory -Force -Path $mp4Dir | Out-Null

        Write-Log "Encoding: $relativePath"
        & $handbrake `
            --input  $mkv.FullName `
            --output $mp4Path `
            --preset $preset `
            --encoder x265 `
            --quality $quality `
            --aencoder copy `
            --subtitle scan `
            --subtitle-burned

        if ($LASTEXITCODE -eq 0) {
            Write-Log "Encoded: $mp4RelPath" "OK"
            [void]$processed.Add($mkv.FullName)
            if (-not $keepmkv) {
                Remove-Item $mkv.FullName -Force
                Write-Log "Deleted source: $($mkv.Name)"
            }
        } else {
            Write-Log "HandBrake failed on $($mkv.Name) (exit $LASTEXITCODE) — will retry next poll." "ERROR"
            # Do not add to $processed so it is retried on the next poll.
        }
    }

    Start-Sleep -Seconds $pollseconds
}
