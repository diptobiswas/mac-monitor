import SwiftUI
import WidgetKit

struct MediumFace<Refresh: View>: View {
    let style: MediumStyle
    let sample: Reading
    let offline: Bool
    @ViewBuilder var refresh: () -> Refresh
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground

    private var mono: Bool { mode != .fullColor || !showsBackground }
    private var ink: Color { mono ? .primary : style.light ? Color(rgb: 0x181a15) : .white }

    private var footer: String {
        let cpu = "CPU " + percent(sample.cpu)
        let ram = "RAM " + percent(sample.memory)
        let disk = sample.freeText + " free"
        switch style {
        case .orbit, .circuit: return disk + "   ·   " + sample.uptimeLabel + " up"
        case .studio: return "Swap " + sample.swapText + "   ·   " + sample.uptimeLabel + " up"
        case .tide, .sierra: return cpu + "   ·   " + disk
        case .chrono, .archive, .signal: return cpu + "   ·   " + ram
        case .cell, .press: return disk + "   ·   " + sample.thermal
        case .original: return ""
        }
    }

    var body: some View {
        VStack(spacing: 1) {
            Canvas { context, size in
                // One compact vector illustration at the size supplied by WidgetKit.
                // Fit the same artwork to smaller phone widths without stretching type.
                let scale = min(size.width / 320, size.height / 100)
                context.translateBy(x: (size.width - 320 * scale) / 2, y: (size.height - 100 * scale) / 2)
                context.scaleBy(x: scale, y: scale)
                let art = InstrumentArt(g: context, r: sample, ink: ink, mono: mono, light: style.light && !mono)
                switch style {
                case .orbit: art.orbit()
                case .sierra: art.sierra()
                case .studio: art.studio()
                case .circuit: art.circuit()
                case .cell: art.cell()
                case .tide: art.tide()
                case .archive: art.archive()
                case .press: art.press()
                case .chrono: art.chrono()
                case .signal: art.signal()
                case .original: break
                }
            }
            .accessibilityLabel(sample.summary(for: style))
            HStack(spacing: 6) {
                Text(footer).fontWeight(.medium)
                Spacer(minLength: 1)
                HStack(spacing: 3) {
                    Image(systemName: offline ? "wifi.slash" : "clock")
                        .foregroundStyle(offline && !mono && !style.light ? Color.orange : ink)
                    Text(sample.date, style: .relative).monospacedDigit()
                }
                .frame(maxWidth: 109, alignment: .trailing)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(offline ? "Offline. " : "")Updated \(sample.date.formatted())")
                refresh()
            }
            .lineLimit(1).minimumScaleFactor(0.71)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(ink.opacity(0.88))
            .padding(.trailing, -4).padding(.bottom, -5)
        }
    }
}

// The axes are measured values in a single sample. Nothing here simulates time-series data.
struct InstrumentArt {
    let g: GraphicsContext
    let r: Reading
    let ink: Color
    let mono: Bool
    let light: Bool
    var muted: Color { ink.opacity(light ? 0.72 : 0.76) }
    var faint: Color { ink.opacity(0.15) }
    var heat: Color { r.thermal == "Normal" ? muted : paint(r.thermal == "Warm" ? 0xffba58 : 0xff7162) }
    func paint(_ hex: Int) -> Color { mono ? ink : Color(rgb: hex) }

    func label(_ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ width: CGFloat,
               _ color: Color? = nil, _ weight: Font.Weight = .semibold,
               _ align: UnitPoint = .leading, design: Font.Design = .default, tracking: CGFloat = 0) {
        let text = Text(verbatim: string).font(.system(size: size, weight: weight, design: design))
            .tracking(tracking).foregroundColor(color ?? ink)
        draw(text, x, y, width, align)
    }
    func draw(_ text: Text, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ align: UnitPoint = .leading) {
        let value = g.resolve(text)
        let actual = value.measure(in: CGSize(width: 1200, height: 120))
        var copy = g
        copy.translateBy(x: x, y: y)
        let factor = min(1, width / max(actual.width, 1))
        copy.scaleBy(x: factor, y: factor)
        copy.draw(value, at: .zero, anchor: align)
    }
    func symbol(_ name: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: Color? = nil) {
        draw(Text(Image(systemName: name)).font(.system(size: size, weight: .semibold))
            .foregroundColor(color ?? ink), x, y, size * 1.7, .center)
    }
    func charge(_ color: Color? = nil, at y: CGFloat = 9) {
        let tone = (r.battery ?? 100) < 20 && !r.plugged ? (light ? paint(0x9f3012) : paint(0xff9471)) : color ?? ink
        let level = Int((Double(r.battery ?? 0) / 25).rounded()) * 25
        let name = r.charging ? "bolt.fill" : r.plugged ? "powerplug.fill" : "battery.\(level)percent"
        symbol(name, 307, y, 12, tone)
        label(percent(r.battery), 292, y, 13, 41, tone, .semibold, .trailing)
    }
    func title(_ name: String, color: Color? = nil) {
        label(name, 1, 9, 14, 162, color, .bold)
        label(r.thermal, 237, 9, 12, 67, heat, .medium, .trailing)
        charge()
    }
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x,y: y,width: w,height: h), cornerRadius: radius)
    }
    func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x-radius, y: y-radius, width: radius * 2, height: radius * 2))
    }
    func line(_ p: CGPoint, _ q: CGPoint, _ color: Color, _ thickness: CGFloat = 1) {
        var path = Path()
        path.move(to: p)
        path.addLine(to: q)
        g.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: thickness, lineCap: .round))
    }
    func gradient(_ colors: [Color], from a: CGPoint, to b: CGPoint) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors), startPoint: a, endPoint: b)
    }
}
