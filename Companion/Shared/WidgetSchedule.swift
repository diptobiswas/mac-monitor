import Foundation

// Earliest requested reload. WidgetKit decides when a new timeline actually runs.
enum WidgetSchedule {
    static let reuse: TimeInterval = 15
    static let interactiveWindow: TimeInterval = 20 * 60

    static func recent(_ time: Date?, within seconds: TimeInterval, now: Date) -> Bool {
        guard let time else { return false }
        return (0..<seconds).contains(now.timeIntervalSince(time))
    }

    static func delay(now: Date, interaction: Date?, lowPower: Bool,
                      macOnLowBattery: Bool, misses: Int) -> TimeInterval {
        let saving = lowPower || macOnLowBattery
        if misses > 0 {
            let minutes = misses == 1 ? 15 : misses == 2 ? 30 : 60
            return TimeInterval(max(saving ? 30 : 0, minutes) * 60)
        }
        if saving { return 30 * 60 }
        return recent(interaction, within: interactiveWindow, now: now) ? 5 * 60 : 15 * 60
    }
}
