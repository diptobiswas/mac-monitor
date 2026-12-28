# Mac Monitor for iPhone

Check a render from the couch. **Sierra** marks the busiest CPU core. **Tide** shows how much RAM your Mac is using and whether it has dipped into swap. **Signal** highlights low battery, heat or an unusually busy core.

[Setup](#setup) · [All ten widget designs](#medium-designs) · [How refresh works](#widget-refresh) · [Privacy and removal](#privacy-and-removal)

![Mac Monitor for iPhone with sample data in the dashboard and the Sierra, Studio and Orbit widgets](preview.jpg)

## Setup

This is a source release for one iPhone and one Mac. Use an Apple silicon Mac running macOS 26 or newer, a physical iPhone running iOS 26 or newer, and Xcode 26 or newer with support for your phone. You need an Apple Development identity with Keychain Sharing, Python 3, and Homebrew installed under `/opt/homebrew`. The [menu bar app](../README.md) is optional.

### 1. Build the iPhone app

Connect and trust your iPhone in Xcode. Enable Developer Mode on the phone if prompted. Start in the repository root. Replace `org.yourname.macmonitor` with your own unique reverse-domain identifier.

```sh
brew install xcodegen openssl@3
cd Companion
./configure.sh org.yourname.macmonitor
open MacMonitorCompanion.xcodeproj
```

Select the same development team for **MacMonitorCompanion** and **MacMonitorWidget** under Signing & Capabilities. Run the **MacMonitorCompanion** scheme on your iPhone. The widget uses the app ID with a `.widget` suffix. Keep the ID, team and shared Keychain group stable for updates. The project and local ID stay outside version control.

### 2. Pair while the phone shows “Waiting for pairing”

Connect both devices to the same trusted local network. Leave the app open. From the same `Companion` folder, list devices and substitute the identifier of your own iPhone in the second command.

```sh
xcrun devicectl list devices
Tools/pair.sh YOUR_IPHONE_IDENTIFIER
```

The script exchanges pairing data over Xcode’s trusted device connection. It builds and signs **Mac Monitor Reader**, installs it under `~/Library/Application Support/Mac Monitor Companion/` and registers a per-user LaunchAgent on TCP port 49786. The reader exits after about 12 seconds of inactivity. The listener stays available while you’re signed in.

Allow Local Network access on iPhone. If macOS asks about incoming connections, check that it names the **Mac Monitor Reader** you built. Keep the firewall enabled. Wait for two authenticated readings and a cached snapshot. If the script times out, check the live dashboard first. `Tools/pair.sh YOUR_IPHONE_IDENTIFIER check` reads the last saved status and cannot prove current connectivity.

### 3. Put it on your Home Screen

In the app, open **Widgets → Medium** and tap a design. Touch and hold the Home Screen, choose **Edit → Add Widget**, search for **Mac Monitor** and add Medium. One selection applies to all Medium placements. Small has its own layout.

Tap the arrow to request a new reading. Tap elsewhere to open the live dashboard, slide across the columns to inspect a core and tap the meter to return to the average. The gallery freezes one snapshot while you compare designs. It labels saved and sample readings.

## Widget refresh

The clock shows the age of the reading. iOS can update that clock without taking a new sample. [WidgetKit decides when automatic reloads run](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date/). These are the earliest times the [scheduler](Shared/WidgetSchedule.swift) requests.

| Condition | Next request |
| --- | --- |
| Within 20 minutes of app use or a refresh tap | 5 minutes |
| Idle | 15 minutes |
| iPhone Low Power Mode or Mac on battery at 20% or less | 30 minutes |
| Repeated failures | 15, 30, then 60 minutes, with a 30-minute minimum on low power |

The dashboard targets one reading per second while open, or one every four seconds in Low Power Mode. It stops polling in the background. The [widget](Shared/Refresh.swift) shares recent results for 15 seconds across sizes. A tap can bypass that cache. If the reader is unreachable, the widget keeps the previous timestamp and marks the reading offline.

## Medium designs

![Ten Medium designs with sample readings](designs.jpg)

| Design | What to look for |
| --- | --- |
| Orbit | CPU, memory and disk in use as three rings. The footer gives remaining storage and uptime. |
| Sierra | Each horizontal position is a processor core. Height represents load. The dot marks the busiest core. |
| Studio | An analog CPU dial with memory, free space, thermal state, swap and uptime. |
| Circuit | One cell per logical core in row order, showing its load percentage. The border marks the highest. |
| Cell | Battery charge, charging or wall power, CPU and RAM bars, free storage and heat. |
| Tide | Memory use fills a sphere. The numbers show used and total RAM, swap, temperature state and CPU. |
| Archive | Bright fins represent free space. Compare available bytes, capacity and percent in use. |
| Press | CPU and RAM in high contrast. Smaller type keeps the power, thermal, disk and uptime context. |
| Chrono | Time since startup at sampling, in days, hours and minutes. The separate clock marks sample age. |
| Signal | Prioritizes serious heat, unplugged battery at 20% or lower, disk or RAM at 90%, warm state or high average load, then an especially busy core or idle CPU capacity. These are display thresholds. |
| Original | Previous compact LED matrix with all measurements. |

The [sampler](Mac/Sampler.swift) reads logical CPU counters. Each Sierra peak represents a core in a single sample. RAM includes active, wired and physically compressed pages. Disk capacity uses decimal units. Thermal state comes from macOS.

## Privacy and removal

The phone and Mac keep separate Secure Enclave keys. [Pairing](Tools/Seal.swift) seals the Mac identity and certificate to a temporary phone key. The [transport](Shared/Transport.swift) pins the certificate, verifies hostname and dates, requires TLS 1.3 and disables cellular access and redirects. The [reader](Mac/main.swift) checks the local subnet, request signature and timestamp before sampling. It accepts one read operation. The [reply](Shared/Wire.swift) is encrypted for that request.

- No account or cloud relay. The phone stores its last snapshot and pairing in a device-only Keychain group. The Mac keeps its local TLS key and pairing files in the owner’s Application Support folder. Keep these, device identifiers and personal readings out of bug reports.
- Neighbors on the network can see traffic timing and wake the reader. Its short duplicate-request history resets on process exit. Use a trusted LAN. Keep both clocks accurate and the Mac awake. Avoid exposing the listener through your router.
- This version supports a single paired phone. It rejects an unexpected phone key or server certificate. Changing devices or renewing the one-year local certificate requires a new pairing process. There is no automatic migration or certificate rotation.
- Run `Mac/install.sh stop` from this folder to unload the reader and disable its LaunchAgent while preserving the pairing. Run `Mac/install.sh` to rebuild and enable it again. Rebuild after updating OpenSSL. To retire the reader, stop it before removing its dedicated Application Support folder. Removing those keys breaks the pairing.

## Checks

Run `Tests/setup.sh` for ID validation and a simulated device lookup, `Tests/refresh.sh` for scheduling and cache behavior, and `Tests/render.sh` for sample, critical and missing readings. To preview the dashboard with synthetic data on a simulator, add the launch argument `-monitor-preview` in Xcode. Use a physical iPhone for pairing.

[MIT license](../LICENSE) · [Dependency notices](../THIRD_PARTY_NOTICES.md)
