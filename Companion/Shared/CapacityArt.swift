import SwiftUI

extension InstrumentArt {
    func cell() {
        let low = (r.battery ?? 100) < 20 && !r.plugged
        let neon = paint(low ? 0xffba60 : 0x8bffb3)
        let deep = paint(low ? 0xf55931 : 0x0ecf9b)
        symbol(r.charging ? "bolt.fill" : r.plugged ? "powerplug.fill" : "battery.50percent", 12, 10, 13, neon)
        label(r.power, 30, 10, 15, 160, neon, .bold)
        label(r.chip, 319, 10, 14, 120, ink, .semibold, .trailing)
        let shell = box(2,30,180,64,16)
        g.stroke(shell, with: gradient([ink.opacity(0.8),neon.opacity(0.35)],from:.zero,to:.init(x:60,y:90)),lineWidth: 2)
        g.fill(box(186,53,4,18,2),with:.color(neon.opacity(0.7)))
        let inside = box(7,35,170,54,11)
        g.fill(inside,with:.color(ink.opacity(0.06)))
        var clipped = g
        clipped.clip(to:inside)
        let level = 170 * CGFloat(r.battery ?? 0) / 100
        clipped.fill(box(7,35,level,54,1),with:gradient([neon, deep,neon],from:.init(x:7,y:35),to:.init(x:12,y:92)))
        for x in stride(from: 6, through: 190, by: 8) {
            var stroke = Path()
            stroke.move(to: .init(x:x,y:30)); stroke.addLine(to:.init(x:x-15,y:93))
            clipped.stroke(stroke,with:.color(.black.opacity(0.12)),lineWidth:1)
        }
        label(percent(r.battery),92,61,40,149,ink,.heavy,.center,design:.rounded,tracking:-1)
        clipped.clip(to: box(7,35,level,54,0))
        let darkArt = InstrumentArt(g: clipped, r:r, ink: .black, mono:mono, light:false)
        darkArt.label(percent(r.battery),92,61,40,149,mono ? .black : Color(rgb:0x06231c),.heavy,.center,design:.rounded,tracking:-1)
        for (i,item) in [("CPU",r.cpu), ("RAM", r.memory)].enumerated() {
            let y = CGFloat(38 + i*39)
            label(item.0,207,y,13,42,muted)
            label(percent(item.1),319,y,19,66,ink,.semibold,.trailing,design:.rounded)
            g.fill(box(207,y+14,112,3,1.5),with:.color(faint))
            g.fill(box(207,y+14,1.12 * CGFloat(item.1 ?? 0),3,1.5),with:.color(neon))
        }
    }

    func tide() {
        let cyan = paint(0x7eeeff)
        let sphere = dot(52,50,46)
        g.fill(sphere,with:.radialGradient(Gradient(colors:[cyan.opacity(0.34),cyan.opacity(0.04)]),
                                          center:.init(x:25,y:14),startRadius:0,endRadius:70))
        var inside = g
        inside.clip(to:sphere)
        if let ram = r.memory {
            let level = 96 - 92 * CGFloat(ram) / 100
            for layer in 0...2 {
                let depth = CGFloat(layer)
                let y = level + depth*4
                var wave = Path()
                wave.move(to:.init(x:0,y:y))
                let crest: CGFloat = layer == 1 ? -16 : 16
                wave.addCurve(to:.init(x:104,y:y),control1:.init(x:43,y:y+crest),control2:.init(x:58,y:y-crest))
                wave.addLine(to:.init(x:104,y:100)); wave.addLine(to:.init(x:0,y:100)); wave.closeSubpath()
                let tint = paint([0x51e7ff, 0x318bfc, 0x164dc9][layer])
                inside.fill(wave,with:gradient([tint.opacity(0.84),paint(0x072363).opacity(0.54)],
                                            from:.init(x:0,y:y-5),to:.init(x:0,y:100)))
                inside.stroke(wave,with:.color(cyan.opacity(0.62)),lineWidth:0.9)
            }
        }
        g.stroke(sphere,with:gradient([cyan,cyan.opacity(0.12),cyan.opacity(0.6)],
                                     from:.init(x:10,y:0),to:.init(x:90,y:100)),lineWidth:1.2)
        g.fill(dot(52,50,39),with:.radialGradient(Gradient(colors:[.black.opacity(0.48),.clear]),
                                            center:.init(x:52,y:50),startRadius:1,endRadius:36))
        label(percent(r.memory),52,49,25,72,.white,.bold,.center,design:.rounded,tracking:-1)
        label("Memory in use",119,11,14,129,cyan,.semibold)
        charge()
        let text = r.usedRAM.map { $0.binaryGB + " GB" } ?? "—"
        label(text,117,42,33,130,ink,.semibold,.leading,tracking:-1.2)
        label(r.totalRAM > 0 ? "of " + r.totalRAM.binaryGB + " GB" : "—",319,46,14,69,muted,.medium,.trailing)
        line(.init(x:119,y:66),.init(x:318,y:66),faint)
        label("Swap  " + r.swapText,119,84,14,115,ink,.medium)
        label(r.thermal,319,84,13,77,heat,.semibold,.trailing)
    }

    func archive() {
        let purple = paint(0xe5bdff)
        label("Storage available",1,10,14,171,purple,.semibold)
        charge()
        label(r.freeText,0,42,36,166,ink,.bold,.leading,design:.rounded,tracking:-1.5)
        label("of " + (r.diskTotal.map(Reading.capacity) ?? "—"),319,29,13,129,muted,.medium,.trailing)
        label(percent(r.diskUsedPercent) + " used",319,49,16,130,ink,.bold,.trailing)
        // Each fin is one fiftieth of the disk. Bright fins show the remaining space.
        let free = 100 - (r.diskUsedPercent ?? 100)
        for i in 0..<50 {
            let x = 2 + CGFloat(i)*6.37
            let filled = i*2 < free
            var path = Path()
            path.move(to:.init(x:x,y:74)); path.addLine(to:.init(x:x+3.7,y:67))
            path.addLine(to:.init(x:x+3.7,y:88)); path.addLine(to:.init(x:x,y:96))
            path.closeSubpath()
            let tone = paint(i < 12 ? 0xff87ba : i < 24 ? 0xeaa1ff : 0x9d86ff)
            g.fill(path,with:gradient(filled ? [ink, tone, tone.opacity(0.65)] : [ink.opacity(0.35),faint],
                                      from:.init(x:x,y:68),to:.init(x:x,y:97)))
        }
    }
}
