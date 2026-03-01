# Disc Rip Automation

A PowerShell pipeline that automatically rips DVDs and Blu-rays to MP4 the moment a disc is inserted — no clicks required.

Insert a disc. It rips. It ejects. You insert the next one. Encoding happens in the background the whole time.

Works on **Windows** and **macOS**.

---

## Requirements

| | Windows | macOS |
|---|---|---|
| **OS** | Windows 10/11 | macOS 12+ |
| **PowerShell** | 5.1 or later | PowerShell 7+ (`pwsh`) |
| **MakeMKV** | Installed with a valid license | Installed with a valid license |
| **HandBrake CLI** | `HandBrakeCLI.exe` | `HandBrakeCLI` via Homebrew or manual download |

---

## Installation

### Windows

1. Clone or download this repository (e.g. to `C:\Scripts\`)
2. Confirm MakeMKV is installed and your license is activated in the GUI
3. Download `HandBrakeCLI.exe` from [handbrake.fr](https://handbrake.fr/downloads2.php) and place it at `C:\Tools\HandBrakeCLI.exe`
4. Set up Task Scheduler to trigger `Invoke-DiscRip.ps1` on disc insert (see [Automation](#automation) below)

### macOS

1. Clone or download this repository (e.g. to `~/Scripts/`)
2. Install PowerShell 7+: `brew install powershell`
3. Install MakeMKV and activate your license in the GUI
4. Install HandBrake CLI:
   ```bash
   brew install handbrake
   # HandBrakeCLI will be at /usr/local/bin/HandBrakeCLI (Intel)
   # or /opt/homebrew/bin/HandBrakeCLI (Apple Silicon)
   ```
5. Optionally set up launchd to trigger `Invoke-DiscRip.ps1` on disc insert (see [Automation](#automation) below)

---

## Scripts

### `Invoke-DiscRip.ps1`
Triggered automatically when a disc is inserted. Rips all qualifying titles from the disc using MakeMKV, then ejects the disc. Exits as soon as the disc is out so you can immediately load the next one.

### `Invoke-DiscEncode.ps1`
A persistent watcher you start once at the beginning of a session. Monitors the MKV output folder and encodes each file to MP4 using HandBrake as they appear. Runs concurrently with ripping so your drive is never idle waiting for an encode to finish.

---

## Usage

**Start the encoder watcher first:**

```powershell
# Windows
.\Invoke-DiscEncode.ps1 --outputfolder "F:\Rips"

# macOS
pwsh -File ./Invoke-DiscEncode.ps1 --outputfolder "/Volumes/Media/Rips"
```

Then insert discs — ripping triggers automatically and the encoder picks up each file as it lands.

### All Parameters

**`Invoke-DiscRip.ps1`**

| Parameter | Required | Default | Description |
|---|---|---|---|
| `--discdrive` | ✅ | — | Disc identifier. Windows: drive letter (e.g. `E:`). macOS: device path (e.g. `/dev/disk2`) or disc index (e.g. `0`). |
| `--outputfolder` | ✅ | — | Root folder for all output |
| `--minlength` | ❌ | `1800` | Minimum title length in seconds. Lower this for TV episodes (e.g. `600`) |
| `--makemkv` | ❌ | Platform default | Path to `makemkvcon` |
| `--logfile` | ❌ | `<outputfolder>/rip.log` | Path to log file |

**`Invoke-DiscEncode.ps1`**

| Parameter | Required | Default | Description |
|---|---|---|---|
| `--outputfolder` | ✅ | — | Same root folder used by the rip script |
| `--quality` | ❌ | `18` | HandBrake RF quality value. Lower = better quality, larger file |
| `--preset` | ❌ | `Super HQ 1080p30 Surround` | HandBrake preset name |
| `--handbrake` | ❌ | Platform default | Path to `HandBrakeCLI` |
| `--logfile` | ❌ | `<outputfolder>/encode.log` | Path to log file |
| `--keepmkv` | ❌ | false | Keep MKV files after encoding |
| `--pollseconds` | ❌ | `30` | How often to check for new MKV files |

### Examples

```powershell
# Windows — standard movie rip
.\Invoke-DiscRip.ps1 --discdrive "E:" --outputfolder "F:\Rips"

# Windows — TV episodes
.\Invoke-DiscRip.ps1 --discdrive "E:" --outputfolder "F:\Rips" --minlength 600

# macOS — rip using device path
pwsh -File ./Invoke-DiscRip.ps1 --discdrive "/dev/disk2" --outputfolder "/Volumes/Media/Rips"

# macOS — rip using disc index
pwsh -File ./Invoke-DiscRip.ps1 --discdrive "0" --outputfolder "/Volumes/Media/Rips"

# Higher quality encode, keep source MKVs (both platforms)
.\Invoke-DiscEncode.ps1 --outputfolder "F:\Rips" --quality 16 --keepmkv
```

---

## Output Structure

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

Each disc gets its own subfolder named from the disc's metadata. If no title can be read, the folder is named `DISC_YYYYMMDD_HHmmss`.

---

## Automation

### Windows — Task Scheduler

To have ripping start automatically on disc insert:

1. Open **Task Scheduler** → **Create Task**
2. **General:** Name it `AutoRipDisc`, enable "Run with highest privileges"
3. **Triggers:** New trigger → On an event, then paste this XML filter:
    ```xml
    <QueryList>
      <Query Id="0" Path="System">
        <Select Path="System">
          *[System[Provider[@Name='Microsoft-Windows-Kernel-PnP'] and EventID=400]]
        </Select>
      </Query>
    </QueryList>
    ```
4. **Actions:** New action
    - Program: `powershell.exe`
    - Arguments: `-ExecutionPolicy Bypass -NonInteractive -File "C:\Scripts\Invoke-DiscRip.ps1" --discdrive "E:" --outputfolder "F:\Rips"`
5. **Settings:** Set "If the task is already running" to "Do not start a new instance"

### macOS — launchd

Create `~/Library/LaunchAgents/com.user.discRip.plist`:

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

Then load it:
```bash
launchctl load ~/Library/LaunchAgents/com.user.discRip.plist
```

> **Note:** `WatchPaths` on `/Volumes` triggers on any volume mount (USB drives, disk images, etc.). The script fails gracefully if `--discdrive` does not match an optical disc. You can also just run the rip script manually after inserting each disc.

---

## License

MIT
