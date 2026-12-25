# Mac Monitor

A native menu bar monitor for Apple silicon. The little laptop in the dashboard shows your last minute of CPU activity. Click its screen to see which apps are busy now, or open a gauge to investigate memory, storage or battery use.

![Mac Monitor dashboard with sample readings](preview.jpg)

The dashboard runs in its own process. When you close it, that process exits and takes its graphics caches with it. The menu bar process keeps a short history so you can catch a spike even if you open the panel a few seconds late.

[Performance measurements and comparison method](BENCHMARKS.md)

## Try it

You’ll need an Apple silicon Mac running macOS 26 or later, with Xcode or Apple’s Command Line Tools and the macOS 26 SDK or newer. There are no third-party packages to install.

Build a local copy from source.

```sh
git clone https://github.com/diptobiswas/mac-monitor.git
cd mac-monitor
```

```sh
work="$(mktemp -d)"
SIGN_IDENTITY=- bash build.sh "$work/Mac Monitor.app" &&
  open "$work/Mac Monitor.app"
```

Look for the waveform in the menu bar. To keep the app, quit it and move the bundle from the temporary folder into Applications. Use a fresh output directory for each build. The command above uses an ad hoc signature for local use. For a development build, set `SIGN_IDENTITY` to your own signing identity.

- **Click** the waveform to open or dismiss the panel. **Option-click** keeps it open while you work elsewhere.
- **Hover** over a CPU or network chart to inspect the history. Hover over a ranked list to hold the rows still while the charts keep moving. Select an app to see its processes.
- **Escape** returns to the overview, then closes it. **Right-click** the waveform for alerts, launch at login, sampling preferences and Quit.

![CPU, memory and battery detail views with sample data](panels.jpg)

## What the readings mean

| View | What to look for |
| --- | --- |
| CPU | User and system load across the whole Mac, uptime, thermal state and the busiest processes. |
| Memory | Active, wired and compressed pages, macOS memory pressure, swap activity and process footprints. |
| Storage | Free space, reclaimable capacity estimates, supported SSD readings and optional folder analysis. |
| Battery | Charge, cycle count, estimated maximum capacity, raw pack capacity and recent process power estimates. |
| Network | Upload and download rates for the selected physical interface. Totals restart when the network path changes. |
| Devices | External volumes and battery levels for supported accessories. |

Mac Monitor samples CPU and network counters every second while open and every five seconds in the background by default. Slower readings such as drive health have separate refresh intervals. Process rankings run only while viewing CPU, Memory or Battery. macOS may restrict access to individual processes, so totals can differ from Activity Monitor.

The optional CPU temperature uses ten read-only, undocumented sensor keys on the 10-core M1 Pro running macOS 26 or 27. Other machines still get the macOS thermal state, which drives alerts. SSD data, battery fields and accessory support vary by hardware. SSD wear shows how much rated endurance the drive reports using.

## Privacy and permissions

Monitoring runs locally without a privileged helper. The app keeps the rolling charts in memory and saves preferences in user defaults. There’s no analytics service or account.

- Process grouping uses executable paths. Standalone Python jobs may show a tool name or an Application Support folder name. Mac Monitor doesn’t read other processes’ arguments or environment variables.
- Folder analysis reads directory entries and file metadata under the local folders you choose. It skips symbolic links and limits traversal. APFS clones can share blocks, so totals are estimates. The app never deletes your files.
- Traffic counters work without Location Services. macOS can require permission to show the Wi-Fi network name. Notifications and launch at login are optional.
- **Test speed** runs Apple’s `networkQuality` only after confirmation. It uploads and downloads data and may use several gigabytes.

## Development

The app uses Swift, AppKit, Core Graphics and a small C bridge for hardware readings. The menu bar process and dashboard exchange data over private pipes.

Run the checks from a logged-in Mac desktop session. The verification build uses its own bundle identifier. Its local screenshots can include process names, Wi-Fi details and connected drives. Keep that directory out of Git and public bug reports.

```sh
checks="$(mktemp -d)"
VERIFY=1 bash build.sh "$checks/Check.app" &&
  "$checks/Check.app/Contents/MacOS/MacMonitor" --verify "$checks" &&
  "$checks/Check.app/Contents/MacOS/MacMonitor" --retention 3
```

The first run checks sample calculations, navigation, ranking behavior and repeated panel creation. The second exercises the monitoring and dashboard processes together, checks sample age and verifies that the renderer exits. For performance comparisons, measure the release build and add both processes’ physical footprints while the panel is open.

## Credits

The M1 sensor identifiers in [Hardware.c](Hardware.c) reference the [Stats sensor list](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift) by Serhiy Mytrovtsiy. See [third-party notices](THIRD_PARTY_NOTICES.md). Mac Monitor is released under the [MIT license](LICENSE).
