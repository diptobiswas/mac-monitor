import AppIntents
import WidgetKit
import Foundation

struct RefreshMonitor: AppIntent {
    static var title: LocalizedStringResource = "Refresh Mac Monitor"
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        // WidgetKit asks for a new timeline when the intent finishes.
        _ = await WidgetFetch.shared.snapshot(manual: true)
        return .result()
    }
}

private struct RefreshResult: Codable {
    let date: Date
    let offline: Bool
    // Optional for compatibility with build 8's last button result.
    let manual: Bool?
    let misses: Int?
    let sampleDate: Date?
}

struct WidgetSnapshot {
    enum Source: String { case widget, button, shared, offline, unpaired }
    let reading: Reading?
    let source: Source
    var misses = 0
    var offline: Bool { source == .offline || source == .unpaired }

    func nextDelay(now: Date, lowPower: Bool) -> TimeInterval {
        let active = try? Vault.load("widget-interaction", as: Date.self)
        let saving = reading.map { !$0.plugged && ($0.battery ?? 100) <= 20 } ?? false
        return WidgetSchedule.delay(now: now, interaction: active, lowPower: lowPower,
                                    macOnLowBattery: saving, misses: misses)
    }
}

// The two sizes and an interactive refresh can arrive together. Join an existing
// request in this process, and reuse a recent completed result across processes.
actor WidgetFetch {
    static let shared = WidgetFetch()
    private var request: Task<WidgetSnapshot, Never>?

    static func noteInteraction() {
        try? Vault.save("widget-interaction", Date.now)
    }

    func snapshot(manual: Bool = false) async -> WidgetSnapshot {
        if manual { Self.noteInteraction() }
        if let request { return await request.value }
        let cached = Vault.latest
        guard let link = try? Vault.load("pair-v2", as: Connection.self) else {
            return WidgetSnapshot(reading: cached, source: .unpaired, misses: 2)
        }
        let now = Date()
        let previous = try? Vault.load("refresh", as: RefreshResult.self)
        if !manual {
            if let previous, WidgetSchedule.recent(previous.date, within: WidgetSchedule.reuse, now: now),
               previous.sampleDate == cached?.date {
                if previous.offline {
                    return WidgetSnapshot(reading: cached, source: .offline, misses: previous.misses ?? 1)
                }
                if cached != nil {
                    return WidgetSnapshot(reading: cached, source: previous.manual == true ? .button : .shared)
                }
            }
            if let cached, abs(now.timeIntervalSince(cached.date)) < WidgetSchedule.reuse {
                return WidgetSnapshot(reading: cached, source: .shared)
            }
        }
        let task = Task<WidgetSnapshot, Never> {
            let outcome: WidgetSnapshot
            do {
                let reading = try await link.read()
                try Vault.remember(reading)
                outcome = WidgetSnapshot(reading: Vault.latest ?? reading, source: manual ? .button : .widget)
            } catch {
                let streak = previous?.sampleDate == cached?.date ? previous?.misses ?? 0 : 0
                outcome = WidgetSnapshot(reading: cached, source: .offline, misses: min(3, streak + 1))
            }
            try? Vault.save("refresh", RefreshResult(date: .now, offline: outcome.offline, manual: manual,
                                                    misses: outcome.misses, sampleDate: outcome.reading?.date))
            return outcome
        }
        request = task
        defer { request = nil }
        return await task.value
    }
}
