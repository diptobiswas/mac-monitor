import SwiftUI
import WidgetKit

extension Color {
    static let graphite = Color(red: 0.048, green: 0.057, blue: 0.074)
    static let seafoam = Color(red: 0.36, green: 0.99, blue: 0.83)
    static let glacier = Color(red: 0.23, green: 0.67, blue: 1)
}

func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "—" }

struct Face: View {
    var body: some View {
        ZStack {
            Color.graphite
            RadialGradient(colors: [.glacier.opacity(0.24), .clear], center: UnitPoint(x: 0.35, y: 0.46), startRadius: 0, endRadius: 167)
            LinearGradient(colors: [.white.opacity(0.055), .clear], startPoint: .topLeading, endPoint: .bottom)
        }
    }
}

// One vertical bank of LEDs per logical processor. No invented history or idle animation.
struct CoreMeter: View {
    let levels: [Int]
    var selected: Int? = nil
    var rows = 10
    var mono = false
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        Canvas { ctx, size in
            guard !levels.isEmpty else { return }
            let step = size.width / CGFloat(levels.count)
            let pitch = size.height / CGFloat(rows)
            let width = step * 0.73
            let height = pitch * 0.71
            let gradient = Gradient(colors: mono ? [.white, .white] : [.glacier, .seafoam, .init(red: 0.91, green: 1, blue: 0.68)])
            for (i, load) in levels.enumerated() {
                let current = selected == i
                let bars = min(rows, Int(ceil(Double(load * rows) / 100)))
                let x = CGFloat(i) * step + (step - width) / 2
                ctx.opacity = selected == nil || current ? 1 : 0.34
                for j in 0..<rows {
                    let y = size.height - pitch * CGFloat(j + 1) + (pitch - height) / 2
                    let rect = CGRect(x: x, y: y, width: width, height: height)
                    let path = Path(roundedRect: rect, cornerRadius: min(height * 0.4, 2))
                    if j < bars {
                        if current { ctx.fill(path, with: .color(.white)) }
                        else {
                            ctx.fill(path, with: .linearGradient(gradient, startPoint: .init(x: x, y: size.height),
                                                                endPoint: .init(x: x, y: 0)))
                        }
                    } else {
                        ctx.fill(path, with: .color(.white.opacity(current ? 0.28 : contrast == .increased ? 0.16 : 0.082)))
                    }
                }
            }
        }
        .accessibilityLabel("Load by core")
        .accessibilityValue(levels.enumerated().map { "\($0.offset + 1), \($0.element) percent" }.joined(separator: ". "))
    }
}

struct Charge: View {
    let sample: Reading
    var mono = false
    var body: some View {
        HStack(spacing: 4) {
            Text(percent(sample.battery)).monospacedDigit()
            if let battery = sample.battery {
                let level = Int((Double(battery) / 25).rounded()) * 25
                Image(systemName: sample.charging ? "battery.100percent.bolt" : "battery.\(level)percent")
                    .foregroundStyle(mono ? Color.white : battery < 20 ? .orange : .seafoam)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(percent(sample.battery)), \(sample.power)")
    }
}

struct DialValue: View {
    let value: Int?
    let size: CGFloat
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(value.map(String.init) ?? "—")
                .font(.system(size: size, weight: .medium, design: .rounded)).tracking(-size * 0.045)
                .monospacedDigit()
            if value != nil {
                Text("%").font(.system(size: size * 0.49, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }.lineLimit(1).minimumScaleFactor(0.68)
    }
}
