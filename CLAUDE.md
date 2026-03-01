# CLAUDE.md — Disc Rip Automation

## Project Overview

An automation pipeline for ripping DVDs and Blu-rays to MP4.
Discs are automatically detected on insert, ripped via MakeMKV, ejected, and then
encoded via HandBrake CLI — all without user interaction. Ripping of a disc and the encoding of a previous output can occur simultaneously.

Compatible with **Windows** (PowerShell 5.1+) and **macOS** (PowerShell 7+).

---

## Architecture

The pipeline is intentionally split into two decoupled scripts so that ripping and
encoding can run concurrently. The optical drive is never blocked waiting for a slow
CPU encode to finish.

```
Disc Insert
    │
    ▼
[Task Scheduler / launchd] ──triggers──▶ Invoke-DiscRip.ps1
                                              │  1. Resolves disc index via makemkvcon
                                              │  2. Reads disc metadata (title)
                                              │  3. Rips all titles via makemkvcon
                                              │  4. Ejects disc
                                              │  5. Exits (drive is immediately free)
                                              │
                                              ▼
                                        <outputfolder>\MKV\<DiscTitle>\*.mkv
                                              │
                                              ▼ (detected on next poll)
                                        Invoke-DiscEncode.ps1  ◀── runs persistently
                                              │  1. Watches MKV output folder
                                              │  2. Waits for file size to stabilize
                                              │  3. Encodes each MKV to MP4 via HandBrakeCLI
                                              │  4. Optionally deletes source MKV
                                              ▼
                                        <outputfolder>\MP4\<DiscTitle>\*.mp4
```

---

## Scripts

| Script | Purpose | How it runs |
|---|---|---|
| `Invoke-DiscRip.ps1` | Rip disc → eject | Triggered by Task Scheduler (Windows) or launchd (macOS) on disc insert |
| `Invoke-DiscEncode.ps1` | Watch MKV folder → encode MP4 | Started manually once; runs persistently |

---

## External Dependencies

| Tool | Role | Windows Default | macOS Default |
|---|---|---|---|
| `makemkvcon` | Headless disc ripping (MakeMKV CLI) | `C:\Program Files (x86)\MakeMKV\makemkvcon.exe` | `/Applications/MakeMKV.app/Contents/MacOS/makemkvcon` |
| `HandBrakeCLI` | Video encoding | `C:\Tools\HandBrakeCLI.exe` | `/usr/local/bin/HandBrakeCLI` (Intel) or `/opt/homebrew/bin/HandBrakeCLI` (Apple Silicon) |

- MakeMKV license must be activated through the GUI at least once before CLI use.
- HandBrakeCLI is a separate download from the HandBrake GUI — get it at handbrake.fr.
- On macOS, both tools can also be installed via Homebrew.
- All paths can be overridden via script parameters.

---

## Script Parameters

### `Invoke-DiscRip.ps1`

| Parameter | Required | Default | Description |
|---|---|---|---|
| `--discdrive` | ✅ | — | Disc identifier. Windows: drive letter (e.g. `E:`). macOS: device path (e.g. `/dev/disk2`) or disc index (e.g. `0`). |
| `--outputfolder` | ✅ | — | Root output folder. MKV subfolder created automatically. |
| `--minlength` | ❌ | `1800` | Minimum title length in seconds. Filters short bonus content. Use `600` for TV episodes. |
| `--makemkv` | ❌ | Platform default (see above) | Path to `makemkvcon` |
| `--logfile` | ❌ | `<outputfolder>\rip.log` | Path to log file |

### `Invoke-DiscEncode.ps1`

| Parameter | Required | Default | Description |
|---|---|---|---|
| `--outputfolder` | ✅ | — | Same root folder used by the rip script |
| `--quality` | ❌ | `18` | HandBrake RF quality. Lower = better quality, larger file. Range: 16–24 is typical. |
| `--preset` | ❌ | `Super HQ 1080p30 Surround` | HandBrake preset name |
| `--handbrake` | ❌ | Platform default (see above) | Path to `HandBrakeCLI` |
| `--logfile` | ❌ | `<outputfolder>\encode.log` | Path to log file |
| `--keepmkv` | ❌ | false | If set, MKV files are not deleted after successful encode |
| `--pollseconds` | ❌ | `30` | How often the encoder checks for new MKV files |

---

## Output Folder Structure

```
<outputfolder>/
├── MKV/
│   └── THE_DARK_KNIGHT/
│       ├── title_00001.mkv
│       └── title_00002.mkv
├── MP4/
│   └── THE_DARK_KNIGHT/
│       ├── title_00001.mp4
│       └── title_00002.mp4
├── rip.log
└── encode.log
```

Disc title is read from disc metadata via `makemkvcon --robot info`. If the title
cannot be determined, the folder is named `DISC_YYYYMMDD_HHmmss`.

---

## Automation Setup

### Windows — Task Scheduler

The rip script is triggered automatically when a disc is inserted.

- **Trigger type:** On an event
- **Log:** `System`
- **Source:** `Microsoft-Windows-Kernel-PnP`
- **Event ID:** `400`
- **Action program:** `powershell.exe`
- **Action arguments:**
  ```
  -ExecutionPolicy Bypass -NonInteractive -File "C:\Scripts\Invoke-DiscRip.ps1" --discdrive "E:" --outputfolder "F:\Rips"
  ```
- **Settings:** "If the task is already running, do not start a new instance"
- **General:** Run with highest privileges

### macOS — launchd

Create a LaunchAgent plist at `~/Library/LaunchAgents/com.user.discRip.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.user.discRip</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/local/bin/pwsh</string>
        <string>-File</string>
        <string>/Users/yourname/Scripts/Invoke-DiscRip.ps1</string>
        <string>--discdrive</string>
        <string>/dev/disk2</string>
        <string>--outputfolder</string>
        <string>/Volumes/Media/Rips</string>
    </array>
    <key>WatchPaths</key>
    <array>
        <string>/Volumes</string>
    </array>
    <key>RunAtLoad</key>
    <false/>
</dict>
</plist>
```

Load it with:
```bash
launchctl load ~/Library/LaunchAgents/com.user.discRip.plist
```

> **Note:** `WatchPaths` on `/Volumes` fires whenever any volume is mounted (USB drives,
> disk images, etc.), not only optical discs. The rip script will fail gracefully if
> `--discdrive` does not match a disc in MakeMKV's enumeration. Alternatively, run
> the rip script manually after inserting each disc.

`Invoke-DiscEncode.ps1` is **not** managed by Task Scheduler or launchd — start it
manually once at the beginning of a ripping session and leave it running.

---

## Typical Session Workflow

```powershell
# 1. Start the encoder watcher (do this once before inserting any discs)
#    Windows:
.\Invoke-DiscEncode.ps1 --outputfolder "F:\Rips"
#    macOS:
pwsh -File ./Invoke-DiscEncode.ps1 --outputfolder "/Volumes/Media/Rips"

# 2. Insert disc — ripping starts automatically via Task Scheduler / launchd
# 3. Disc ejects when rip is complete
# 4. Insert next disc immediately — encoding runs concurrently in the background
# 5. Repeat until done
```

---

## Common Invocations

```powershell
# Windows — standard movie rip
.\Invoke-DiscRip.ps1 --discdrive "E:" --outputfolder "F:\Rips"

# Windows — TV episodes (shorter minimum title length)
.\Invoke-DiscRip.ps1 --discdrive "E:" --outputfolder "F:\Rips" --minlength 600

# macOS — rip using device path
pwsh -File ./Invoke-DiscRip.ps1 --discdrive "/dev/disk2" --outputfolder "/Volumes/Media/Rips"

# macOS — rip using disc index (first optical drive)
pwsh -File ./Invoke-DiscRip.ps1 --discdrive "0" --outputfolder "/Volumes/Media/Rips"

# Encode at higher quality, keep source MKVs (both platforms)
.\Invoke-DiscEncode.ps1 --outputfolder "F:\Rips" --quality 16 --keepmkv

# Non-default tool paths
.\Invoke-DiscRip.ps1 --discdrive "E:" --outputfolder "F:\Rips" --makemkv "D:\Tools\makemkvcon.exe"
```

---

## Key Implementation Notes

- **Drive index resolution:** MakeMKV uses a numeric drive index (`disc:0`, `disc:1`).
  Both scripts resolve the user-supplied `--discdrive` identifier to an index by parsing
  the `DRV:` lines from `makemkvcon --robot info all`. This approach works identically
  on Windows (device ID is a drive letter, e.g. `E:`) and macOS (device ID is a path,
  e.g. `/dev/disk2`). A bare integer like `0` is accepted as a direct disc index on
  both platforms, bypassing enumeration.
- **File stability check:** The encoder polls file size twice with a 5-second gap before
  starting HandBrake. This prevents encoding a file that MakeMKV is still writing.
- **Idempotency:** Both scripts skip files that already have a corresponding output.
  Re-running is safe.
- **Error handling:** If MakeMKV fails, the disc is still ejected and the script exits
  with code 1. Failed HandBrake encodes are not added to the processed-files set so they
  are retried on the next poll.
- **Naming convention:** Scripts follow PowerShell's `Verb-Noun.ps1` convention using
  approved verbs (`Invoke`, `Start`, `Export`, etc.). Run `Get-Verb` to see all approved verbs.
- **PowerShell version:** `Invoke-DiscRip.ps1` is compatible with PS 5.1+ on Windows
  and PS 7+ on macOS. Use `pwsh` on macOS.

---

## Potential Enhancements

- **Multi-drive support:** Run multiple instances of `Invoke-DiscRip.ps1` with different
  `--discdrive` values pointing to the same `--outputfolder`. The encoder handles all
  output from a single watcher.
- **Notification on completion:** Add platform-appropriate notifications — `Send-MailMessage`
  or Windows toast on Windows; `osascript` on macOS.
- **Automatic preset selection:** Detect disc type (DVD vs Blu-ray) via MakeMKV info
  output and apply different HandBrake presets accordingly.
- **Queue persistence:** Write a queue state file so `Invoke-DiscEncode.ps1` can resume
  correctly after a system restart without re-encoding completed files.
- **GUI wrapper:** A simple WPF/Winforms front-end (Windows) or SwiftUI wrapper (macOS)
  could show encode progress and queue status without requiring an open terminal.

---

## Coding Guidance

- **Before Implementing:** Make sure to search DeepWiki for any relevant documentation on any dependency you plan on using (e.g., MakeMKV, Handbrake, etc.).
- **Cross-platform:** Use `$IsWindows -ne $false` / `$IsMacOS -eq $true` for platform detection (compatible with both PS 5.1 and PS 7+). Prefer `Join-Path` over string concatenation for all path construction.
