import Foundation

struct Reading: Codable, Equatable {
    let date: Date
    let chip: String
    let cores: [Int]
    let usedRAM: UInt64?
    let totalRAM: UInt64
    let swap: UInt64?
    let diskFree: UInt64?
    let diskTotal: UInt64?
    let battery: Int?
    let plugged: Bool
    let charging: Bool
    let thermal: String
    let uptime: Int

    var cpu: Int? {
        guard !cores.isEmpty else { return nil }
        return Int((Double(cores.reduce(0, +)) / Double(cores.count)).rounded())
    }

    var memory: Int? {
        guard let usedRAM, totalRAM > 0 else { return nil }
        return min(100, Int((100 * Double(usedRAM) / Double(totalRAM)).rounded()))
    }
    var power: String { charging ? "Charging" : plugged ? "Plugged in" : battery == nil ? "Unavailable" : "On battery" }

    // Only for the gallery, design previews and isolated tests.
    static let example = Self(date: .now.addingTimeInterval(-84), chip: "M5 Max",
        cores: [16, 35, 57, 79, 44, 59, 31, 27, 18, 7, 20, 38, 65, 84, 47, 29, 12, 8],
        usedRAM: 39 << 30, totalRAM: 64 << 30, swap: 2 << 30,
        diskFree: 1_241_000_000_000, diskTotal: 2_000_000_000_000, battery: 86,
        plugged: true, charging: true, thermal: "Normal", uptime: 120302)
}
