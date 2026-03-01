# Project Memory — Disc Rip Automation

## Key Architecture
- Two decoupled PowerShell scripts: rip-only (`Invoke-DiscRip.ps1`) and encode-only (`Invoke-DiscEncode.ps1`)
- Cross-platform: Windows (PS 5.1+) and macOS (PS 7+)
- Platform detection: `$IsWindows -ne $false` / `$IsMacOS -eq $true` (works in PS5.1 and PS7+)

## Cross-Platform Drive Resolution
- Use `makemkvcon --robot info all` to enumerate drives — works on both platforms
- DRV line format: `DRV:index,visible,enabled,flags,"drive_name","device_id"`
  - Windows device_id: `E:` (drive letter)
  - macOS device_id: `/dev/disk2` or `/dev/rdisk2`
- Accept bare integer as direct disc index (bypasses enumeration)
- `/dev/disk2` and `/dev/rdisk2` are equivalent on macOS — match both

## Default Tool Paths
- MakeMKV Windows: `C:\Program Files (x86)\MakeMKV\makemkvcon.exe`
- MakeMKV macOS: `/Applications/MakeMKV.app/Contents/MacOS/makemkvcon` (then Homebrew fallbacks)
- HandBrakeCLI Windows: `C:\Tools\HandBrakeCLI.exe`
- HandBrakeCLI macOS: `/usr/local/bin/HandBrakeCLI` (Intel) or `/opt/homebrew/bin/HandBrakeCLI` (Apple Silicon)

## Disc Ejection
- Windows: `Shell.Application` COM object with drive letter
- macOS: `diskutil eject /dev/diskN`

## Automation
- Windows: Task Scheduler triggered by Kernel-PnP Event ID 400
- macOS: launchd LaunchAgent with `WatchPaths` on `/Volumes` (fires on any volume mount, not just optical)

## IDE Diagnostics Note
- VS Code spell-checker flags domain terms (makemkvcon, discdrive, outputfolder, etc.) as "Unknown word" at Information severity — these are false positives, not real errors
