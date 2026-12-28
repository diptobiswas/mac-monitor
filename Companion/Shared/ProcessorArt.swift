import SwiftUI

extension InstrumentArt {
    func orbit() {
        title(r.chip + "   /   " + r.processorLabel)
        for (i, name) in ["CPU", "RAM", "DISK"].enumerated() {
            let value = [r.cpu, r.memory, r.diskUsedPercent][i]
            let x = CGFloat(51 + 109 * i), y: CGFloat = 61, radius: CGFloat = 34
            let a = paint([0xff536f, 0x33bac7, 0x9e6fff][i])
            let b = paint([0xffba72, 0x86ffdb, 0xe5adff][i])
            let end = -90 + 3.6 * Double(value ?? 0)
            let ring = StrokeStyle(lineWidth: 7.6, lineCap: .round)
            g.stroke(dot(x, y, radius), with: .color(a.opacity(0.21)), style: ring)
            if end > -90 {
                var path = Path()
                path.addArc(center: CGPoint(x: x, y: y), radius: radius, startAngle: .degrees(-90),
                            endAngle: .degrees(end), clockwise: false)
                g.stroke(path, with: gradient([b,a], from: .init(x: x+12,y: y-radius), to: .init(x: x-10,y: y+radius)), style: ring)
                let theta = end * .pi / 180
                g.fill(dot(x+radius*cos(theta),y+radius*sin(theta),1.8), with: .color(.white))
            }
            label(percent(value), x, y-6, 21, 52, ink, .bold, .center, design: .rounded, tracking: -0.8)
            label(name, x, y+11, 10, 46, b, .bold, .center, tracking: 1)
        }
    }

    func sierra() {
        let sun = paint(0xffd59c), pink = paint(0xff96a1)
        label("Core load", 1, 9, 14, 96, sun, .bold)
        if let peak = r.peak {
            label("Peak  \(peak.load)%   ·   Core \(peak.number)", 160, 9, 13, 155, ink, .semibold, .center)
        }
        charge()
        guard r.cores.count > 1 else {
            label("CPU  " + percent(r.cpu), 160, 58, 28, 235, ink, .semibold, .center)
            return
        }
        let step = CGFloat(313) / CGFloat(r.cores.count-1)
        let points = r.cores.enumerated().map { i, value in
            CGPoint(x: 3 + CGFloat(i) * step, y: 80 - CGFloat(value) * 0.51)
        }
        for y: CGFloat in [29, 54.5, 80] {
            var rule = Path()
            rule.move(to: .init(x: 0,y: y))
            rule.addLine(to: .init(x: 319,y: y))
            g.stroke(rule, with: .color(ink.opacity(0.23)), style: .init(lineWidth: 0.7, dash: [2,3]))
        }
        var ridge = Path()
        ridge.move(to: points[0])
        for pair in zip(points,points.dropFirst()) {
            let mid = (pair.0.x + pair.1.x) / 2
            ridge.addCurve(to: pair.1, control1: .init(x: mid,y: pair.0.y), control2: .init(x: mid,y: pair.1.y))
        }
        var fill = ridge
        fill.addLine(to: .init(x: 316,y: 81))
        fill.addLine(to: .init(x: 3,y: 81))
        fill.closeSubpath()
        g.fill(fill, with: gradient([sun,pink.opacity(0.78),paint(0xca7fff).opacity(0.12)],
                                  from: .init(x: 0,y: 28),to: .init(x: 0,y: 81)))
        var contours = g
        contours.clip(to: fill)
        for h in stride(from: 6, through: 54, by: 6) {
            contours.translateBy(x: 0,y: 6)
            contours.stroke(ridge, with: .color(ink.opacity(0.38 - Double(h)/180)),lineWidth: 0.7)
        }
        g.stroke(ridge, with: gradient([pink,sun,pink,sun], from: .zero,to: .init(x: 315,y: 0)), lineWidth: 2)
        if let peak = r.peak {
            let p = points[peak.number-1]
            g.fill(dot(p.x,p.y,9), with: .color(sun.opacity(0.25)))
            g.fill(dot(p.x,p.y,4), with: .color(sun))
            g.fill(dot(p.x,p.y,2), with: .color(ink))
        }
        label("01", 1, 92, 11, 25, muted, .medium, .leading, design: .monospaced)
        label("RAM  \(percent(r.memory))   ·   \(r.thermal)", 160, 92, 12, 215, ink, .medium, .center)
        label(String(format:"%02d", r.cores.count), 319, 92, 11, 25, muted, .medium, .trailing, design: .monospaced)
    }

    func studio() {
        let red = paint(0xc23b19)
        let center = CGPoint(x: 77,y: 80)
        func pt(_ v: Double, _ radius: CGFloat) -> CGPoint {
            let t = (195 + 1.5*v) * Double.pi / 180
            return CGPoint(x: center.x + cos(t)*radius, y: center.y + sin(t)*radius)
        }
        for i in 0...50 {
            let major = i.isMultiple(of: 5)
            let v = Double(i*2)
            let tint = i >= 40 ? red : ink
            line(pt(v,major ? 62 : 69),pt(v,73),tint,major ? 1.8 : 0.75)
            if major && i.isMultiple(of: 10) {
                let pos = pt(v,52)
                label("\(i*2)",pos.x,pos.y,9,21,tint,.semibold,.center,design:.monospaced)
            }
        }
        if let cpu = r.cpu {
            line(center, pt(Double(cpu),39), red, 2.2)
            line(pt(Double(cpu),61),pt(Double(cpu),72),red,2.6)
            g.fill(dot(center.x,center.y,5), with: .color(ink))
            g.fill(dot(center.x,center.y,2), with: .color(red))
        }
        label("CPU", 12, 85, 12, 40, muted, .bold, .leading, design: .monospaced)
        label(percent(r.cpu), 149, 86, 23, 63, ink, .heavy, .trailing, tracking: -1)
        line(.init(x: 158,y: 5),.init(x: 158,y: 94),faint)
        label(r.chip,172,10,15,84,ink,.bold)
        charge()
        for (i, item) in [("RAM",r.ramText),("Free",r.freeText),("Heat",r.thermal)].enumerated() {
            let y = CGFloat(i*23 + 40)
            line(.init(x: 172,y: y-12),.init(x: 318,y: y-12),faint)
            label(item.0,172,y,12,40,muted,.medium)
            label(item.1,318,y,14,100,ink,.bold,.trailing,design:.rounded)
        }
    }

    func circuit() {
        let hot = paint(0xff8b43)
        title(r.processorLabel + "   /   load %",color: hot)
        let count = r.cores.count
        let rows = max(1,min(4,Int(ceil(Double(count)/8))))
        let columns = max(1,Int(ceil(Double(count)/Double(rows))))
        let w = 219 / CGFloat(columns), h = 75 / CGFloat(rows)
        for (i,v) in r.cores.enumerated() {
            let x = CGFloat(i%columns)*w, y = 23 + CGFloat(i/columns)*h
            let fill = CGFloat(v)/100
            let tile = box(x+0.5,y+0.5,w-3,h-3,4)
            let bright = v >= 64
            g.fill(tile, with: .color(hot.opacity(mono ? 0.12 + fill * 0.32 : bright ? 0.82 + 0.18 * fill : 0.10 + 0.73 * fill)))
            if r.peak?.number == i+1 { g.stroke(tile, with: .color(ink), lineWidth: 1.3) }
            label(String(v),x+w/2-1,y+h/2-1,13,w-6,bright ? (mono ? ink : .black) : ink,.bold,.center,design:.monospaced)
        }
        label("CPU", 272, 33, 12, 85, hot, .bold, .center, tracking: 1)
        label(percent(r.cpu),272,58,35,89,ink,.bold,.center,design:.rounded,tracking:-1.5)
        label("RAM " + percent(r.memory),272,87,13,88,muted,.semibold,.center)
    }
}
