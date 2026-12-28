import SwiftUI
import WidgetKit

enum MediumStyle: String, Codable, CaseIterable, Identifiable {
    case orbit, sierra, studio, circuit, cell, tide, archive, press, chrono, signal, original

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var focus: String {
        switch self {
        case .orbit: "Resource usage"
        case .sierra: "Peak core"
        case .studio: "Processor load"
        case .circuit: "Every core"
        case .cell: "Power source"
        case .tide: "Memory & swap"
        case .archive: "Disk space"
        case .press: "CPU & RAM"
        case .chrono: "Since startup"
        case .signal: "What stands out"
        case .original: "All readings"
        }
    }

    private static let key = "medium-design-v1"
    static var current: Self {
        #if targetEnvironment(simulator)
        return Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .orbit
        #else
        return (try? Vault.load(key, as: Self.self)) ?? .orbit
        #endif
    }

    func choose() throws {
        #if targetEnvironment(simulator)
        UserDefaults.standard.set(rawValue, forKey: Self.key)
        #else
        try Vault.save(Self.key, self)
        #endif
        guard Self.current == self else { throw LinkError.storage }
        WidgetCenter.shared.reloadTimelines(ofKind: "MacMonitor")
    }

    var light: Bool { self == .press || self == .studio }
    var colors: [Color] {
        switch self {
        case .orbit: [.init(rgb: 0x201e35), .init(rgb: 0x080913), .init(rgb: 0x111727)]
        case .sierra: [.init(rgb: 0x301847), .init(rgb: 0x713c6b), .init(rgb: 0x291b42)]
        case .studio: [.init(rgb: 0xfff7e6), .init(rgb: 0xefe5d1), .init(rgb: 0xd7c9ad)]
        case .circuit: [.init(rgb: 0x241a18), .init(rgb: 0x110f10), .init(rgb: 0x0f0e10)]
        case .cell: [.init(rgb: 0x0a372e), .init(rgb: 0x031e1d), .init(rgb: 0x061510)]
        case .tide: [.init(rgb: 0x163a5f), .init(rgb: 0x082443), .init(rgb: 0x031327)]
        case .archive: [.init(rgb: 0x361d45), .init(rgb: 0x231738), .init(rgb: 0x110f21)]
        case .press: [.init(rgb: 0xe2ff54), .init(rgb: 0xd6fc44), .init(rgb: 0xb9eb42)]
        case .chrono: [.init(rgb: 0x242426), .init(rgb: 0x111113), .init(rgb: 0x050506)]
        case .signal: [.init(rgb: 0x1b2030), .init(rgb: 0x0d111d), .init(rgb: 0x070911)]
        case .original: [.init(rgb: 0x151d27), .init(rgb: 0x0b0e13)]
        }
    }
}

extension Color {
    init(rgb hex: Int) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}

struct WidgetSurface: View {
    let style: MediumStyle
    var body: some View {
        if style == .original { Face() }
        else {
            LinearGradient(colors: style.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

extension Reading {
    var uptimeLabel: String {
        let h = max(0, uptime) / 3600
        return h >= 24 ? "\(h / 24)d \(h % 24)h" : "\(h)h \(uptime / 60 % 60)m"
    }
    var diskUsedPercent: Int? {
        guard let diskFree, let diskTotal, diskTotal > 0, diskFree <= diskTotal else { return nil }
        let amount = Int((100 * (1 - Double(diskFree) / Double(diskTotal))).rounded())
        return diskFree > 0 ? min(amount, 99) : 100
    }
    var processorLabel: String { cores.isEmpty ? "No core data" : "\(cores.count) cores" }
    var peak: (number: Int, load: Int)? {
        guard let index = cores.indices.max(by: { cores[$0] < cores[$1] }) else { return nil }
        return (index + 1, cores[index])
    }
    var ramText: String { usedRAM.map { "\($0.binaryGB)/\(totalRAM.binaryGB) GB" } ?? "—" }
    var swapText: String { swap.map { $0.binaryGB + " GB" } ?? "—" }
    var freeText: String { diskFree.map(Reading.capacity) ?? "—" }
    static func capacity(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .decimal)
    }

    struct Highlight {
        let symbol: String
        let title: String
        let value: String
        let detail: String
        let color: Color
    }

    // Only use directly observed conditions. No synthetic health scores or time-to-empty estimates.
    var highlight: Highlight {
        if thermal == "Critical" || thermal == "Hot" {
            return .init(symbol: "thermometer.high", title: "Thermal state", value: thermal,
                         detail: "Pause heavy tasks to cool down", color: .init(rgb: 0xff6856))
        }
        if let battery, !plugged, battery <= 20 {
            return .init(symbol: "battery.25percent", title: "On battery", value: percent(battery),
                         detail: "Connect a charger soon", color: .init(rgb: 0xffb347))
        }
        if let diskUsedPercent, diskUsedPercent >= 90 {
            return .init(symbol: "internaldrive.fill", title: "Disk space left", value: freeText,
                         detail: "\(diskUsedPercent)% used · Review large files", color: .init(rgb: 0xffae62))
        }
        if let memory, memory >= 90 {
            return .init(symbol: "memorychip.fill", title: "RAM in use", value: percent(memory),
                         detail: "\(ramText) · Swap \(swapText)", color: .init(rgb: 0xdeb1ff))
        }
        if thermal == "Warm" || (cpu ?? 0) >= 80 {
            return .init(symbol: "cpu.fill", title: "CPU load", value: percent(cpu),
                         detail: "Thermal state · \(thermal)", color: .init(rgb: 0xff9771))
        }
        if let peak, peak.load >= 75 {
            return .init(symbol: "waveform.path.ecg", title: "Busiest core", value: percent(peak.load),
                         detail: "Core \(peak.number) · \(percent(cpu)) average", color: .init(rgb: 0x64eaff))
        }
        if cpu == nil {
            return .init(symbol: "cpu", title: "Processor", value: "No data",
                         detail: "Refresh to check CPU load", color: .init(rgb: 0xa9bbcc))
        }
        return .init(symbol: "leaf.fill", title: "CPU idle", value: percent(cpu.map { 100 - $0 }),
                     detail: "\(chip) · \(thermal) thermal state", color: .init(rgb: 0x79faba))
    }

    func summary(for style: MediumStyle) -> String {
        let full = "\(chip), CPU \(percent(cpu)), memory \(ramText), swap \(swapText), \(freeText) free, \(thermal), \(power) \(percent(battery)), uptime \(uptimeLabel)"
        switch style {
        case .signal: return "\(highlight.title), \(highlight.value), \(highlight.detail). " + full
        case .circuit: return full + ". " + cores.enumerated().map { "Core \($0.offset + 1), \($0.element) percent" }.joined(separator: ". ")
        case .sierra: return full + (peak.map { ", busiest core \($0.number), \($0.load) percent" } ?? "")
        default: return full
        }
    }
}
