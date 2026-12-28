import SwiftUI

struct Dashboard: View {
    let session: Session
    @State private var showWidgets = false

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        heading
                        if session.state != .live { status }
                        if let reading = session.reading {
                            Processor(reading: reading)
                            Details(reading: reading)
                        } else {
                            Spacer()
                            Image(systemName: "laptopcomputer.and.iphone")
                                .font(.system(size: 86, weight: .thin))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity).accessibilityHidden(true)
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height - 38, alignment: .topLeading)
                    .padding(.horizontal, 23).padding(.vertical, 18)
                }
            }
            .background {
                ZStack {
                    Color.graphite
                    RadialGradient(colors: [.glacier.opacity(0.13), .clear],
                                   center: UnitPoint(x: 0.64, y: 0.38), startRadius: 0, endRadius: 340)
                }.ignoresSafeArea()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showWidgets = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.grid.2x2")
                            Text("Widgets").font(.subheadline.weight(.semibold))
                        }
                    }
                        .accessibilityLabel("Home Screen widgets")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let reading = session.reading {
                        Charge(sample: reading).font(.subheadline.weight(.semibold)).padding(.horizontal, 6)
                    }
                }
            }
            .sheet(isPresented: $showWidgets) { WidgetGuide(reading: session.reading, offline: session.state != .live) }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.macName).font(.largeTitle.weight(.semibold)).tracking(-1.2).lineLimit(2).minimumScaleFactor(0.68)
            HStack(spacing: 7) {
                if let value = session.reading {
                    Text("\(value.chip)  ·  \(value.cores.count) cores")
                    Spacer(minLength: 0)
                    if session.state == .live {
                        Image(systemName: "lock.fill").foregroundStyle(Color.seafoam)
                            .accessibilityLabel("Verified Mac")
                        Text("Live").foregroundStyle(Color.seafoam)
                    } else {
                        Text(value.date, style: .relative)
                    }
                }
            }.foregroundStyle(.secondary).font(.subheadline.weight(.medium))
        }
    }

    @ViewBuilder private var status: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch session.state {
            case .connecting: Label("Connecting…", systemImage: "wifi")
            case .waiting: Label("Waiting for pairing", systemImage: "link")
            case .expired: Text("Pairing timed out")
            case .offline:
                switch session.error {
                case .handshake: Label("Connection stalled", systemImage: "hourglass")
                case .invalid, .empty: Label("Mac identity unverified", systemImage: "lock.trianglebadge.exclamationmark")
                default: Label("Mac offline", systemImage: "wifi.slash")
                }
            case .storage: Text("Can’t access Keychain")
            case .live: EmptyView()
            }
            Group {
                switch session.state {
                case .waiting, .expired:
                    Text("Keep this screen open while your Mac sends its pairing key.")
                case .offline:
                    switch session.error {
                    case .denied: Text("Allow Local Network in Settings for Mac Monitor, then try again.")
                    case .wifi: Text("Connect to the same Wi-Fi as your paired Mac.")
                    case .handshake: Text("Check your Mac for a firewall prompt for Mac Monitor Reader. Keep both devices on the same Wi-Fi.")
                    case .invalid, .empty: Text("No new readings accepted. Check the pairing on your Mac.")
                    case .stale: Text("Check that both devices use automatic date and time.")
                    default: Text("Wake your Mac and join the same Wi-Fi. Check Local Network access in Settings.")
                    }
                case .storage: Text("Unlock your iPhone and try again.")
                default: EmptyView()
                }
            }.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if [.offline, .expired, .storage].contains(session.state) {
                Button("Try again") { session.reconnect() }.buttonStyle(.glass)
            }
        }.font(.headline)
    }
}

struct Processor: View {
    let reading: Reading
    @State private var focus: Int?
    @State private var pinned: Int?
    private var selection: Int? { (focus ?? pinned).flatMap { reading.cores.indices.contains($0) ? $0 : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                DialValue(value: selection.map { reading.cores[$0] } ?? reading.cpu, size: 76)
                Text(selection.map { "Core \($0 + 1)" } ?? "CPU").font(.headline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("meter-label")
                Spacer(minLength: 0)
                Label(reading.thermal, systemImage: "thermometer.medium")
                    .font(.subheadline.weight(.medium)).foregroundStyle(reading.thermal == "Normal" ? Color.seafoam : .orange)
            }
            GeometryReader { geometry in
                CoreMeter(levels: reading.cores, selected: selection, rows: 22)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { point in
                            guard !reading.cores.isEmpty else { return }
                            let fraction = point.location.x / geometry.size.width
                            focus = min(reading.cores.count - 1, max(0, Int(fraction * CGFloat(reading.cores.count))))
                        }
                        .onEnded { point in
                            let tap = abs(point.translation.width) < 5
                            pinned = tap && pinned != nil ? nil : focus
                            focus = nil
                        })
                    .sensoryFeedback(.selection, trigger: selection)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("core-meter")
                    .accessibilityLabel("CPU cores")
                    .accessibilityValue(selection.map { "Core \($0 + 1), \(reading.cores[$0]) percent" } ?? "Average \(percent(reading.cpu))")
                    .accessibilityAdjustableAction { direction in
                        guard !reading.cores.isEmpty else { return }
                        switch direction {
                        case .increment: pinned = min(reading.cores.count - 1, (pinned ?? -1) + 1)
                        case .decrement: pinned = (pinned ?? 0) > 0 ? (pinned ?? 0) - 1 : nil
                        @unknown default: break
                        }
                    }
            }.frame(height: 168)
            HStack {
                Text("01")
                Spacer()
                Text(selection != nil ? "Tap to show average" : "Slide to inspect cores")
                Spacer()
                Text(String(format: "%02d", reading.cores.count))
            }.font(.caption).monospacedDigit().foregroundStyle(.white.opacity(0.68))
        }
        .accessibilityElement(children: .contain)
    }
}

private struct Details: View {
    let reading: Reading

    private func ram(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        return String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
    }

    private func disk(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .decimal)
    }

    var body: some View {
        VStack(spacing: 21) {
            gauge("Memory", value: "\(ram(reading.usedRAM)) of \(reading.totalRAM >> 30) GB",
                  fraction: Double(reading.memory ?? 0) / 100, color: .seafoam)
            let free = min(reading.diskFree ?? 0, reading.diskTotal ?? 0)
            gauge("Storage", value: "\(disk(reading.diskFree)) free", fraction: reading.diskFree == nil ? 0 :
                1 - Double(free) / Double(max(1, reading.diskTotal ?? 0)), color: .glacier)
            Divider()
            row("Swap", value: ram(reading.swap))
            row("Power", value: reading.power)
            row("Uptime", value: "\(reading.uptime / 86400)d  \(reading.uptime / 3600 % 24)h  \(reading.uptime / 60 % 60)m")
        }
    }

    func row(_ name: String, value: String) -> some View {
        HStack {
            Text(name).fontWeight(.medium)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
    func gauge(_ name: String, value: String, fraction: Double, color: Color) -> some View {
        VStack(spacing: 10) {
            row(name, value: value)
            ProgressView(value: fraction).tint(color).accessibilityHidden(true)
        }
    }
}
