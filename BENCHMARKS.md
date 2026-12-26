# How much does the monitor use?

## Version 1.1.0 · Build 11

After opening and closing the dashboard, the installed development-signed build used **10.52 MB** median physical memory on the M1 Pro below. This was a 30-second sample with 31 observations and no dashboard or security worker running. The temporary security worker adds memory while checks run. The public ad hoc build and its peak during a check haven’t been benchmarked here.

## Earlier dashboard comparison · Builds 5 and 6

On a 10-core M1 Pro with 16 GiB running macOS 27.2.1, the two open-dashboard runs had median footprints of **21.94 and 25.43 MB**. Those figures are 61–66% below the previous build and 59–64% below an earlier measurement of CleanMyMac Menu. These are observations on a working Mac. Workload, display, memory pressure, OS and app settings can all change the result.

| State | Product | Median MB | p95 MB | Peak MB | Mean CPU | Interrupt wakeups/s |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Overview | Mac Monitor 5 | 64.46 | 70.08 | 70.52 | 1.241% | 3.80 |
| Overview | Mac Monitor 6 | 21.94 | 25.84 | 25.86 | 0.585% | 2.28 |
| Overview | Mac Monitor 6, installed | 25.43 | 25.71 | 25.72 | 0.591% | 2.65 |
| Overview | CleanMyMac Menu 5.8.0 | 61.64 | 105.94 | 106.87 | 4.860% | 3.82 |
| After close | Mac Monitor 5 | 15.03 | 15.16 | 15.16 | 0.023% | 0.30 |
| After close | Mac Monitor 6 | 10.90 | 11.03 | 11.03 | 0.013% | 0.23 |
| After close | Mac Monitor 6, installed | 10.86 | 10.96 | 10.96 | 0.009% | 0.20 |
| After close | CleanMyMac Menu 5.8.0 | 62.05 | 62.13 | 62.13 | 0.174% | 1.67 |
| After tour | Mac Monitor 6 | 10.11 | 10.18 | 10.19 | 0.013% | 0.27 |

## What was measured

- December 25, 2026. Separate one-minute runs with 61 observations at 1 Hz per condition. Physical footprint uses decimal MB. Each sample includes the status process plus its renderer when open. CPU time is relative to one core. Wakeups count interrupts only. The table excludes the external measurement tool.
- The two build 6 overview runs used the same executable before and after installation. Both Mac Monitor builds used optimized, development-signed releases with the same default history cadence. Each started with the 360 × 462 point overview pinned on screen, then closed via the menu item. The public build defaults to local ad hoc signing with a separate bundle ID and generic process attribution.
- The reference here is **only CleanMyMac Menu**, measured earlier the same day alongside build 5 with both panels visible and separated. Its 430 × 698 point dashboard includes other features. The main app and other services are excluded. Build 6 was tested separately. In the earlier paired trial, build 5 measured 58.25 MB open and 14.06 MB closed. There was other activity on the machine during these tests.
- The 10 MB stretch target after closing remains a goal. Results for the overview do not describe every view or background task. Expanding Battery can start a temporary System Information query, for example. Mac Monitor measures system activity and has no cleaner or malware scanner.

## Visiting each view

Each cell lists median footprint, mean CPU as a percentage of one core and interrupt wakeups per second. The short windows make these readings more sensitive to workload changes.

| Panel | Build 5 | Build 6, run 1 | Build 6, run 2 |
| --- | ---: | ---: | ---: |
| CPU | 60.26 MB, 1.941%, 4.55/s | 29.96 MB, 1.816%, 2.99/s | 23.80 MB, 1.756%, 3.13/s |
| Memory | 60.34 MB, 1.929%, 4.70/s | 30.19 MB, 1.624%, 2.56/s | 23.59 MB, 1.695%, 3.13/s |
| Battery | 60.61 MB, 2.174%, 5.26/s | 30.82 MB, 2.043%, 3.13/s | 25.59 MB, 2.123%, 3.13/s |
| Storage | 50.69 MB, 0.924%, 3.41/s | 30.71 MB, 0.959%, 2.84/s | 29.72 MB, 0.869%, 3.27/s |
| Network | 56.15 MB, 1.149%, 5.40/s | 31.02 MB, 0.872%, 2.70/s | 30.22 MB, 1.080%, 2.56/s |
| Devices | 47.32 MB, 0.658%, 2.98/s | 31.21 MB, 0.486%, 2.70/s | 30.27 MB, 0.456%, 3.56/s |
| Back to overview | 61.54 MB, 1.362%, 3.70/s | 31.44 MB, 0.590%, 2.85/s | 30.50 MB, 0.607%, 3.13/s |

For these tours only, the optimized app included a test driver that clicked the real buttons. Each view stayed on screen for ten seconds. The sampler collected eight observations one second apart, starting about two seconds after each change. The figures include both Mac Monitor processes and exclude temporary system tools. The after-tour minute in the first table started about three seconds after the second tour closed.

### Opening the dashboard

Eight targeted menu item presses per build gave median times of 274 ms in build 5 and 236 ms in build 6. Timing ran from the Accessibility press to the first appearance of the expected dashboard window in the on-screen window list. This measures window availability. It cannot establish the exact time that pixels reached the display. An 80 ms goal remains open. In the ten seconds measured after eight closes, median footprints were 15.19 MB and 11.17 MB respectively.

## Reproduce on a Mac

Use a release build from the [build instructions](README.md#try-it) and keep the display awake. Find the status process ID using Activity Monitor before opening the dashboard. Set `monitor` to that PID. Option-click the waveform to pin the overview. Run the first measurement and close the dashboard before running the second.

```sh
work="$(mktemp -d)"
xcrun swiftc -O Bench/dashboards.swift -o "$work/dashboards"
"$work/dashboards" visible "$monitor" 0 60
# Dismiss Mac Monitor, then run this command.
"$work/dashboards" solo "$monitor" 0 60
```

The [sampler](Bench/dashboards.swift) checks child count, process identity, timing and on-screen window geometry. It requires a continuous valid interval. For a simultaneous measurement with CleanMyMac 5 Menu, replace `visible` and `solo` with `open` and `closed`, and replace 0 with the Menu PID. Keep the dashboards apart for the open run. This does not inspect the pixels. Keep raw logs private.
