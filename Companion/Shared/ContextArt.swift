import SwiftUI

extension InstrumentArt {
    func press() {
        label(r.chip.uppercased(),1,9,13,120,ink,.heavy,.leading,design:.monospaced,tracking:0.7)
        label(r.uptimeLabel.uppercased() + " UP",160,9,12,136,ink,.bold,.center,design:.monospaced)
        charge()
        line(.init(x:0,y:22),.init(x:320,y:22),ink,1.5)
        line(.init(x:159,y:22),.init(x:159,y:97),ink,1.5)
        for (index,value) in [r.cpu, r.memory].enumerated() {
            let x = index == 0 ? CGFloat(0) : 171
            label(index == 0 ? "CPU" : "RAM",x+1,35,12,50,ink,.black,tracking:1.2)
            let note = index == 0 ? r.processorLabel.uppercased() : r.ramText
            label(note,x+146,35,11,95,muted,.semibold,.trailing,design:.monospaced)
            label(percent(value),x-1,70,56,149,ink,.black,.leading,tracking:-3.4)
        }
    }

    func chrono() {
        let amber = paint(0xffcd81)
        let hours = max(0,r.uptime)/3600
        title("Time since startup",color: amber)
        let groups = [String(format:"%02d", hours/24), String(format:"%02d",hours%24),String(format:"%02d",max(0,r.uptime)/60%60)]
        for (i, number) in groups.enumerated() {
            let x = CGFloat(i*109+2)
            let plate = box(x,25,98,55,7)
            g.fill(plate,with:gradient([ink.opacity(0.17),ink.opacity(0.07)],from:.init(x:0,y:28),to:.init(x:0,y:78)))
            g.stroke(plate,with:.color(ink.opacity(0.14)),lineWidth:0.65)
            label(number,x+49,52,45,88,i==2 ? amber : ink,.bold,.center,design:.rounded,tracking:-1)
            line(.init(x:x,y:52),.init(x:x+98,y:52),.black.opacity(0.78),1.6)
            line(.init(x:x+2,y:53.7),.init(x:x+96,y:53.7),ink.opacity(0.14),0.7)
            label(["DAYS","HOURS","MINUTES"][i],x+49,92,10,97,muted,.bold,.center,design:.monospaced,tracking:1.4)
        }
    }

    func signal() {
        let item = r.highlight
        let tint = mono ? ink : item.color
        let c = CGPoint(x:51,y:50)
        g.fill(dot(51,50,50),with:.radialGradient(Gradient(colors:[tint.opacity(0.42),tint.opacity(0.12),.clear]),
                                                    center:c,startRadius:0,endRadius:50))
        // A fixed optical halo frames the selected condition. It is not a health score.
        for i in 0..<48 {
            let t = CGFloat(i) / 48 * 2 * .pi
            let ray = 39 + 9 * pow(cos(t - 0.6), 2)
            let opacity = 0.36 + 0.55 * abs(cos(t+0.7))
            line(.init(x:c.x+cos(t)*32,y:c.y+sin(t)*32),
                 .init(x:c.x+cos(t)*ray,y:c.y+sin(t)*ray), tint.opacity(opacity), 2.4)
        }
        g.stroke(dot(51,50,27),with:.color(tint.opacity(0.4)),lineWidth:1)
        symbol(item.symbol, 51, 50, 24, tint)
        label(item.title,118,11,15,130,tint,.bold)
        charge()
        label(item.value,116,47,42,203,ink,.semibold,.leading,design:.rounded,tracking:-1.6)
        label(item.detail,118,83,14,202,muted,.medium)
    }
}
