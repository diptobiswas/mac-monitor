# Mac Monitor

Watch your Mac from the menu bar or your iPhone.

**New in 1.2.0** · [Mac Monitor for iPhone](Companion/) brings ten new Medium widget designs, tap-to-refresh and a live per-core dashboard to your local Wi-Fi network. [Build and pair the companion](Companion/#setup) · [Download source](https://github.com/diptobiswas/mac-monitor/archive/refs/tags/v1.2.0.zip)

[![iPhone dashboard and three widget designs with sample readings](Companion/preview.jpg)](Companion/)

## Mac menu bar app

A native menu bar monitor for Apple silicon. The little laptop in the dashboard shows your last minute of CPU activity. Click its screen to see which apps are busy now, or open a gauge to investigate memory, storage or battery use.

**[1.1.0](https://github.com/diptobiswas/mac-monitor/releases/tag/v1.1.0)** · Open the shield to investigate a new service, check an app’s signature or see what changed from your saved reference.

![Security overview and review of a sample service listening on TCP port 8080](security.png)

## Security review

Suppose you see `node` listening on port 8080. Open **Listening services** to see the process ID and, when available, the app or launch job behind it. **Check signature** checks the running process. If there’s a matching startup file to review, jump straight to it.

- Recognize a change? Choose **I recognize this** and confirm **Mark expected**. This updates the local comparison for that item. It grants no permissions. You can undo the latest decision during the session.
- Unsure? Leave the item flagged, pin the guide while you investigate, then choose **Check again**. A listening port alone doesn’t tell you whether anyone can reach it.
- Want to check a download? Open **Inspect app** and drag in one local `.app` from Finder. Mac Monitor checks its signature and sealed files without launching it. A valid signature alone can’t establish that software is safe.

The 14 checks cover XProtect and its remediation component, Gatekeeper, System Integrity Protection, the system volume, FileVault, the firewall, running apps, startup files and their permissions, visible TCP listeners beyond localhost, selected remote access ports, Wi-Fi encryption and system proxy settings.

Checks run every 15 minutes while monitoring is active and after wake, network changes, app launches or changes in monitored startup folders. Nearby events are grouped. The panel shows up to 12 recent checks and identifies readings it couldn’t verify. Alerts are optional.

**Limits** · Mac Monitor helps you investigate changes. It doesn’t scan every file for malware, block activity or read private permission grants. Short-lived processes can be missed. You control system protections and app permissions in macOS.

## Dashboard

![Earlier dashboard with sample readings](preview.jpg)

The dashboard runs in its own process. When you close it, that process exits and takes its graphics caches with it. The menu bar process keeps a short history so you can catch a spike even if you open the panel a few seconds late.

[Performance measurements and comparison method](BENCHMARKS.md)

## Build the menu bar app

You’ll need an Apple silicon Mac running macOS 26 or later, with Xcode or Apple’s Command Line Tools and the macOS 26 SDK or newer. The standalone Mac app requires no third-party packages. The optional [iPhone companion and reader](Companion/#setup) have separate installation steps.

Download the [1.2.0 source ZIP](https://github.com/diptobiswas/mac-monitor/archive/refs/tags/v1.2.0.zip), unzip it and open Terminal in the extracted folder. Or get the same version with Git.

```sh
git clone --branch v1.2.0 --depth 1 https://github.com/diptobiswas/mac-monitor.git
cd mac-monitor
```

From that folder, build and open a local copy.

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
| Security | Changes to startup jobs and listening services, recent results and signature checks. |

Mac Monitor samples CPU and network counters every second while open and every five seconds in the background by default. Slower readings such as drive health have separate refresh intervals. Process rankings run only while viewing CPU, Memory or Battery. macOS may restrict access to individual processes, so totals can differ from Activity Monitor.

The optional CPU temperature uses ten read-only, undocumented sensor keys on the 10-core M1 Pro running macOS 26 or 27. Other machines still get the macOS thermal state, which drives alerts. SSD data, battery fields and accessory support vary by hardware. SSD wear shows how much rated endurance the drive reports using.

## Privacy and permissions

Monitoring runs locally without a privileged helper. The app keeps the rolling charts in memory and saves preferences in user defaults. There’s no analytics service or account.

- The first complete readings of startup jobs and listening services become local references. User defaults store fingerprints for these comparisons. The recent check history and app inspection results stay in memory. **Copy details** places the selected evidence on your clipboard, where it may include process names, job labels and port numbers.
- Process grouping uses executable paths. Standalone Python jobs may show a tool name or an Application Support folder name. Mac Monitor doesn’t read other processes’ arguments or environment variables.
- Folder analysis reads directory entries and file metadata under the local folders you choose. It skips symbolic links and limits traversal. APFS clones can share blocks, so totals are estimates. The app never deletes your files.
- Traffic counters work without Location Services. macOS can require permission to show the Wi-Fi network name. Notifications and launch at login are optional.
- **Test speed** runs Apple’s `networkQuality` only after confirmation. It uploads and downloads data and may use several gigabytes.

## Development

The app uses Swift, AppKit, Core Graphics and a small C bridge for hardware readings. The menu bar process and dashboard exchange data over private pipes.

Run the checks from a logged-in Mac desktop session. The verification build uses its own bundle identifier. Local test output can include process names, security readings, Wi-Fi details and connected drives. Keep that directory out of Git and public bug reports.

```sh
checks="$(mktemp -d)"
VERIFY=1 bash build.sh "$checks/Check.app" &&
  "$checks/Check.app/Contents/MacOS/MacMonitor" --verify-security &&
  "$checks/Check.app/Contents/MacOS/MacMonitor" --verify "$checks" &&
  "$checks/Check.app/Contents/MacOS/MacMonitor" --retention 3
```

The security test runs the worker with isolated preferences and a temporary folder, checks the installed Calculator app and exercises change review and undo. It expects at least one readable startup job and a complete startup inventory. The next command tests sample calculations, all seven views, inline review controls, ranking behavior and repeated panel creation. The last exercises the monitoring and dashboard processes together, checks sample age and verifies that the renderer exits. For performance comparisons, measure the release build and add both processes’ physical footprints while the panel is open.

## Credits

The M1 sensor identifiers in [Hardware.c](Hardware.c) reference the [Stats sensor list](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift) by Serhiy Mytrovtsiy. See [third-party notices](THIRD_PARTY_NOTICES.md). Mac Monitor is released under the [MIT license](LICENSE).
