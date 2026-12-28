import SwiftUI
import WidgetKit

struct MonitorFace<Refresh: View>: View {
    let reading: Reading?
    let small: Bool
    var offline = false
    var paired = true
    @ViewBuilder var refresh: () -> Refresh
    @Environment(\.widgetRenderingMode) private var mode
    private var mono: Bool { mode != .fullColor }
    private var quiet: Color { .white.opacity(0.74) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let r = reading {
                header(r)
                Spacer(minLength: 3)
                HStack(alignment: .center, spacing: small ? 7 : 11) {
                    VStack(alignment: .leading, spacing: -3) {
                        Text("CPU").font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundStyle(quiet)
                        DialValue(value: r.cpu, size: small ? 35 : 38).invalidatableContent()
                    }.fixedSize(horizontal: true, vertical: false)
                    CoreMeter(levels: r.cores, rows: small ? 8 : 10, mono: mono)
                        .frame(maxHeight: small ? 40 : 51).widgetAccentable()
                    if !small { capacity(r) }
                }
                Spacer(minLength: 3)
                HStack(spacing: 5) {
                    if small {
                        VStack(alignment: .leading, spacing: 3) {
                            field("RAM", percent(r.memory))
                            age(r)
                        }
                        Spacer(minLength: 0)
                    } else {
                        field("Swap", r.swap.map { $0.binaryGB + " GB" } ?? "—")
                        Spacer(minLength: 2)
                        Label(uptime(r.uptime), systemImage: "arrow.up.to.line")
                            .labelStyle(CompactLabel()).accessibilityLabel("Uptime \(uptime(r.uptime))")
                        Spacer(minLength: 2)
                        age(r)
                    }
                    refresh()
                }
                .font(.system(size: small ? 13 : 12, weight: .medium))
                .padding(.bottom, -4).padding(.trailing, -4)
            } else {
                Image(systemName: "laptopcomputer").font(.title)
                Spacer()
                Text(paired ? "Mac offline" : "Open Mac Monitor").font(.headline)
                HStack {
                    Text(paired ? "Check Wi-Fi" : "Pair your Mac").font(.caption).foregroundStyle(quiet)
                    Spacer()
                    if paired { refresh() }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .lineLimit(1).minimumScaleFactor(0.76)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func header(_ r: Reading) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "laptopcomputer").font(.system(size: 15, weight: .medium))
            if !small {
                Text(r.chip).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 4)
                Label(r.thermal, systemImage: "thermometer.medium").labelStyle(CompactLabel())
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(mono ? .white : r.thermal == "Normal" ? Color.seafoam : .orange)
            }
            Spacer(minLength: 2)
            if r.plugged && !r.charging {
                Image(systemName: "powerplug.fill").font(.system(size: 11))
                    .accessibilityLabel("Plugged in")
            }
            Charge(sample: r, mono: mono).font(.system(size: small ? 12 : 14, weight: .medium)).fixedSize()
        }
    }

    private func capacity(_ r: Reading) -> some View {
        VStack(spacing: 9) {
            meter("RAM", r.usedRAM.map { "\($0.binaryGB)/\(r.totalRAM >> 30) GB" } ?? "—",
                  fraction: Double(r.memory ?? 0) / 100, color: .seafoam)
            let free = Double(r.diskFree ?? 0) / Double(max(1, r.diskTotal ?? 0))
            meter("Free", r.diskFree.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .decimal) } ?? "—",
                  fraction: free, color: .glacier)
        }
        .font(.system(size: 12, weight: .medium)).frame(width: 110).padding(.leading, 5)
    }

    private func meter(_ label: String, _ text: String, fraction: Double, color: Color) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 2) {
                Text(label).foregroundStyle(quiet)
                Spacer(minLength: 0)
                Text(text).monospacedDigit()
            }
            GeometryReader { geo in
                Capsule().fill(.white.opacity(0.14)).overlay(alignment: .leading) {
                    Capsule().fill(mono ? .white : color)
                        .frame(width: geo.size.width * min(1, max(0, fraction))).widgetAccentable()
                }
            }.frame(height: 3)
        }.accessibilityElement(children: .combine)
    }

    private func uptime(_ seconds: Int) -> String {
        let hours = seconds / 3600
        return hours >= 24 ? "\(hours / 24)d \(hours % 24)h" : "\(hours)h \(seconds / 60 % 60)m"
    }
    private func field(_ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(quiet)
            Text(value).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
    private func age(_ r: Reading) -> some View {
        HStack(spacing: 3) {
            if offline { Image(systemName: "wifi.slash").foregroundStyle(.orange).accessibilityLabel("Offline") }
            Text(r.date, style: .relative).monospacedDigit()
        }.font(.system(size: 12, weight: .medium)).foregroundStyle(quiet)
        .accessibilityLabel("Last reading \(r.date.formatted())")
    }
}

private struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon; configuration.title }
    }
}

extension UInt64 {
    var binaryGB: String {
        (Double(self) / 1_073_741_824).formatted(.number.precision(.fractionLength(0...1)))
    }
}

struct RefreshSymbol: View {
    var body: some View {
        Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold))
            .frame(width: 36, height: 36)
            .background(.primary.opacity(0.12), in: Circle())
            .contentShape(Circle())
    }
}
