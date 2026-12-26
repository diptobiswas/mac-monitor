import AppKit

// Keep text on the regular glass legible in both appearances. Reserve the
// brighter system tints for non-text accents and the segments of the shield.
let reviewSecondary = Color(name:nil) { appearance in
    let high = appearance.bestMatch(from:[.accessibilityHighContrastAqua,.accessibilityHighContrastDarkAqua,.aqua,.darkAqua])
    return high == .accessibilityHighContrastAqua || high == .accessibilityHighContrastDarkAqua ?
        .labelColor : .labelColor.withAlphaComponent(0.79)
}
let reviewAccent = Color(name:nil) { appearance in
    appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? Color(0x93CEFF) : Color(0x002045)
}
let reviewControl = Color(name:nil) { appearance in
    appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? Color(0xffffff,0.09) : Color(0x000000,0.065)
}

extension GuardLevel {
    var color: Color {
        switch self {
        case .pass: return mint
        case .info: return ice
        case .unknown: return muted
        case .review: return gold
        case .alert: return .systemRed
        }
    }
    var glyph: String {
        switch self {
        case .pass: return "checkmark.circle"
        case .info: return "info.circle"
        case .unknown: return "questionmark.circle"
        case .review: return "exclamationmark.triangle"
        case .alert: return "exclamationmark.octagon"
        }
    }
}

extension Surface {
    // Glass remains the panel's live backdrop. Over a very dark desktop,
    // light-mode glass alone can be mid-gray. Bound the content contrast.
    func drawReviewBacking() {
        let dark = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        let strong = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        (dark ? Color.black.withAlphaComponent(strong ? 0.28 : 0.10) :
                Color.white.withAlphaComponent(strong ? 0.38 : 0.23)).setFill()
        bounds.fill()
    }
    static let guardBadge = R(x:146,y:421,width:105,height:32)
    static func guardHeight(_ count: Int) -> CGFloat { 269 + CGFloat(max(1,count)) * 31 }

    func drawGuardBadge() {
        let level: GuardLevel = paused ? .unknown : security.level
        let badge = Self.guardBadge.insetBy(dx:3,dy:3)
        box(badge, level.color.withAlphaComponent(0.12), 13)
        sf(level.needsReview ? "exclamationmark.shield.fill" : "shield.lefthalf.filled",158,429,16,level.color)
        label(paused ? "Security" : security.badge,175,429,67,12,ink,.medium,.center)
    }

    func buildSecurity(_ add: (Action,R,String,String?) -> Void) {
        if let page = reviewPage {
            accessibilitySummary = page.summary
            for hit in page.hits { add(hit.action,hit.rect,hit.name,hit.tip) }
            return
        }
        let s = security
        accessibilitySummary = (paused ? "Paused. " : "") + s.headline + ". " + s.summary + ". " + s.message
        add(.info,R(x:12,y:49,width:336,height:100),accessibilitySummary,"How security checks work")
        add(paused ? .pause : s.busy ? .review(.cancel) : .guardRefresh,R(x:15,y:154,width:161,height:32),
            paused ? "Resume monitoring" : s.busy ? "Cancel security check" : "Check this Mac now",nil)
        add(.guardInspect,R(x:184,y:154,width:161,height:32),"Inspect an app’s code signature","Choose one local app to verify without opening it")
        add(.guardHistory,R(x:12,y:191,width:336,height:34),"Recent security checks, \(s.moments.count) this session","Recent checks and warnings")
        for (i,check) in s.ordered.enumerated() {
            let y = 227 + CGFloat(i)*31
            add(.guardRow(check.id),R(x:12,y:y,width:336,height:31),
                check.title + ", " + check.level.caption + ", " + check.value,"Review details")
        }
        add(.guardPrivacy,R(x:12,y:bounds.height-39,width:336,height:31),
            "App permissions checklist",nil)
    }

    func drawSecurity() {
        if let page = reviewPage { page.draw(); return }
        let s = security, rows = s.ordered
        let accent: GuardLevel = paused ? .unknown : s.level
        let ctx = NSGraphicsContext.current!.cgContext
        let center = CGPoint(x:66,y:98)
        ctx.saveGState()
        ctx.setLineCap(.round)
        // One segment per result, in the same order as the rows below.
        let n = max(1,rows.count), step = 2 * CGFloat.pi / CGFloat(n)
        for i in 0..<n {
            let a = CGFloat(i)*step - .pi/2
            let shade = rows.isEmpty ? edge : rows[i].level.color
            ctx.setLineWidth(5.5)
            ctx.setStrokeColor(shade.cgColor)
            ctx.addArc(center:center,radius:39,startAngle:a+0.105,endAngle:a+step-0.105,clockwise:false)
            ctx.strokePath()
        }
        ctx.restoreGState()
        box(R(x:36,y:68,width:60,height:60),accent.color.withAlphaComponent(0.10),30)
        sf(accent.needsReview ? "exclamationmark.shield.fill" : "shield.lefthalf.filled",49,81,34,accent.color)
        label(paused ? "Checks paused" : s.headline,124,64,201,18,ink,.semibold)
        label(s.summary,124,92,218,13,ink,.regular)
        label(s.message,124,114,218,13,reviewSecondary)
        sf("info.circle",322,67,15,sub)
        for (x,text,icon) in [(15.0,paused ? "Resume" : s.busy ? "Cancel" : "Check now",paused ? "play.fill" : s.busy ? "xmark" : "arrow.clockwise"),
                              (184.0,"Inspect app","app.badge.checkmark")] {
            let color = x == 15 ? ice : ink
            box(R(x:x,y:154,width:161,height:32),color.withAlphaComponent(x == 15 ? 0.12 : 0.065),16)
            sf(icon,x+23,162,16,color)
            label(text,x+44,162,106,13,x == 15 ? reviewAccent : ink,.medium,.center)
        }
        label("Recent checks",20,200,125,13,reviewSecondary,.medium)
        let offset = 12-s.moments.count
        for i in 0..<12 {
            let h:CGFloat = i<offset ? 5 : 13
            let color = i<offset ? edge : s.moments[i-offset].level.color
            box(R(x:153+CGFloat(i)*14,y:208-h/2,width:8,height:h),color,4)
        }
        sf("chevron.right",330,203,10,sub)
        line(226)
        if rows.isEmpty { label("Results appear here after the first check.",15,235,330,12,sub,.regular,.center) }
        for (i,check) in rows.enumerated() {
            let y = 227 + CGFloat(i)*31
            if check.level.needsReview { box(R(x:12,y:y+1,width:336,height:29),check.level.color.withAlphaComponent(0.09),10) }
            sf(check.level.glyph,20,y+8,15,check.level.color)
            label(check.title,44,y+7,149,13,ink,.medium)
            label(check.value,194,y+7,128,13,check.level.needsReview ? ink : reviewSecondary,
                  check.level.needsReview ? .semibold : .regular,.right)
            sf("chevron.right",330,y+11,10,sub)
        }
        let base = bounds.height-39
        line(base-2)
        sf("hand.raised.fill",20,base+9,14,sub)
        label("Review app permissions",44,base+7,272,13,ink,.medium)
        sf("chevron.right",329,base+10,11,sub)
    }
}
