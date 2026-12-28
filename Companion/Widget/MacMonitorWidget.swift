import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let reading: Reading?
    var offline = false
    var paired = true
    var style: MediumStyle = .current
}

struct MonitorProvider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, reading: .example) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Entry(date: .now, reading: Vault.latest))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let family = context.family == .systemMedium ? "medium" : "small"
        if context.isPreview {
            completion(Timeline(entries: [placeholder(in: context)], policy: .never))
            return
        }
        Task {
            let snapshot = await WidgetFetch.shared.snapshot()
            let now = Date()
            let delay = snapshot.nextDelay(now: now, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
            let entry = Entry(date: now, reading: snapshot.reading, offline: snapshot.offline,
                              paired: snapshot.source != .unpaired)
            // Overwrite one content-free receipt per size. It records timeline delivery to
            // WidgetKit, not proof of a rendered frame. Never include readings or identity.
            let receipt = "timeline " + snapshot.source.rawValue + " request-" + String(Int(delay))
            let url = URL.cachesDirectory.appending(path: "monitor.timeline-" + family)
            try? Data(receipt.utf8).write(to: url, options: .atomic)
            completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(delay))))
        }
    }
}

struct WidgetView: View {
    let entry: Entry
    @Environment(\.widgetFamily) var family

    private var selected: MediumStyle {
        family == .systemMedium && entry.reading != nil ? entry.style : .original
    }

    var body: some View {
        Group {
            if selected != .original, let reading = entry.reading {
                MediumFace(style: selected, sample: reading, offline: entry.offline) { refresh }
            } else {
                MonitorFace(reading: entry.reading, small: family == .systemSmall, offline: entry.offline, paired: entry.paired) { refresh }
            }
        }
        .containerBackground(for: .widget) { WidgetSurface(style: selected) }
    }

    private var refresh: some View {
        Button(intent: RefreshMonitor()) { RefreshSymbol() }
            .buttonStyle(.plain).accessibilityLabel("Refresh Mac Monitor")
    }
}

@main struct MacMonitorWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MacMonitor", provider: MonitorProvider()) { WidgetView(entry: $0) }
            .configurationDisplayName("Mac Monitor")
            .description("Choose a Medium design in Mac Monitor. Tap the arrow for a fresh reading.")
            .supportedFamilies([.systemMedium, .systemSmall])
    }
}
