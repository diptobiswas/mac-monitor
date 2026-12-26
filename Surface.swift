import AppKit

enum Action: Equatable {
    case guardRefresh, guardInspect, guardRow(String), guardHistory, guardPrivacy, review(ReviewAction)
    case page(Page), back, settings, activity, pause, scan, speed, location, consumer(Int), device(Int), info
}

// Compare just what is visible. A new sample always advances both plots, even
// if rounding gives exactly the same CPU and network text as the last sample.
struct Overview {
    struct Gauge: Equatable {
        let fraction:Double?
        let value, caption:String
        init(_ fraction:Double?,_ value:String,_ caption:String) {
            self.fraction=fraction; self.value=value; self.caption=caption
        }
    }
    let model, status, foot, chip, load, thermal, network, down, up, devices:String
    let paused, caution:Bool
    let memory, storage, battery:Gauge

    init(_ data:Snapshot,_ signal:Signal,_ paused:Bool) {
        self.paused=paused
        let m=data.m, h=data.h, d=data.d, n=data.n
        let stale=data.age>6 && data.at != .distantPast
        let normal=signal.page == nil && signal.title=="Running smoothly"
        status=paused ? "Paused" : stale ? "Updating" : normal ? "Hardware normal" : signal.title
        caution=paused || stale || signal.warning || (signal.page == nil && !normal)
        model=h.charge == nil ? "Mac":m.chip == "Apple M1 Pro" ? "MacBook Pro":"MacBook"
        foot=paused || stale ? (data.at == .distantPast ? "—":"As of "+clockText(data.at)) : "Live  ·  1s"
        chip=m.chip
        load=percent(data.load)
        thermal=h.cpuTemp == nil ? h.thermal:temp(h.cpuTemp)+"  ·  "+h.thermal
        let used=m.active+m.wired+m.compressed
        let mem=m.hasVM ? Double(used)/Double(max(1,m.total)):nil
        memory=Gauge(mem,m.hasVM ? bytes(used,ram:true):"—",m.pressure)
        let free=d.free.flatMap { f in d.total.map{Double(f)/Double(max(1,$0))} }
        storage=Gauge(free.map{1-$0},bytes(d.free),free.map{percent(100*(1-$0))+" used"} ?? "Storage")
        battery=Gauge(h.charge.map{Double($0)/100},percent(h.charge.map(Double.init)),h.power)
        network=n.name
        down="↓  "+rate(n.down)
        up="↑  "+rate(n.up)
        let count=d.devices.count
        devices=(d.devices.first?.name ?? "None connected")+(count>1 ? "  +\(count-1)":"")
    }

    static let gauges=(0..<3).map { R(x:10+$0*114,y:170,width:112,height:125) }
    static let networkRow=R(x:10,y:303,width:340,height:64)
    static let rates=R(x:18,y:337,width:213,height:22)
    static let deviceRow=R(x:10,y:371,width:340,height:43)
    static let display=R(x:33,y:69,width:142,height:79)
    static let duplex=R(x:233,y:316,width:84,height:34)
}

final class Hit: NSButton {
    var command = Action.back
    private var lastLabel:String?, lastTip:String?, selected:Bool?
    func describe(_ text:String,_ tip:String?,_ active:Bool) {
        if lastLabel != text {setAccessibilityLabel(text); lastLabel=text}
        if lastTip != tip {toolTip=tip; lastTip=tip}
        if selected != active {setAccessibilitySelected(active); selected=active}
    }
    override var acceptsFirstResponder:Bool { true }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        if isHighlighted || window?.firstResponder === self {
            box(bounds.insetBy(dx:1,dy:1),Color(0xffffff,0.08),11,stroke:ice,width:1.5)
        }
    }
    override func becomeFirstResponder() -> Bool {
        let result=super.becomeFirstResponder()
        needsDisplay=true; (superview as? Surface)?.checkFreeze()
        return result
    }
    override func resignFirstResponder() -> Bool {
        needsDisplay=true
        DispatchQueue.main.async { [weak self] in (self?.superview as? Surface)?.checkFreeze() }
        return super.resignFirstResponder()
    }
}

final class Surface:NSView {
    override var isFlipped:Bool {true}
    var detail:Bool {page != nil}
    private let menuOrder:[Page] = [.cpu,.memory,.disk,.battery,.network,.devices]
    var page:Page?
    var data = Snapshot()
    var security = GuardState()
    var reviewPage: ReviewPage? {
        didSet {
            if (reviewPage?.allowsDrop == true) != (oldValue?.allowsDrop == true) {
                if reviewPage?.allowsDrop == true { registerForDraggedTypes([.fileURL]) }
                else { unregisterDraggedTypes() }
            }
        }
    }
    var reviewDirty = false
    var securityWasStale = true
    private var previousBadge = ""
    private var overview:Overview?
    var paused=false, quiet=false, low=10, scanning=false, testing=false
    var analysis:Analysis?
    var speedResult:String?
    var act:((Action)->Void)?
    var buttons=[Hit]()
    var hover=NSPoint(x:-1,y:-1)
    var frozen:[Consumer]?
    var rows:[Consumer] { frozen ?? (data.ranking == page ? data.m.rows : []) }
    var accessibilitySummary = ""
    static let width:CGFloat = 360
    static func height(_ page:Page?,_ count:Int=0) -> CGFloat {
        switch page {
        case nil:return 462
        case .security:return guardHeight(count)
        case .cpu,.memory,.battery:return 494
        case .disk:return 473
        case .network:return 420
        case .devices:return CGFloat(107+max(1,count)*75)
        }
    }
    init() {
        super.init(frame:R(x:0,y:0,width:360,height:462))
        // The foreground plots and symbols are SDR. Keep the display's native
        // pixel scale and leave the underlying NSGlassEffectView to AppKit.
        wantsLayer=true
        layer?.contentsFormat = .RGBA8Uint
        layerContentsRedrawPolicy = .duringViewResize
        arc.mask=arcMask
        for tile in Tile.allCases {
            let part:CALayer
            switch tile {
            case .display:part=displayPlot.host
            case .duplex:part=networkPlot.host
            case .arc:part=arc
            default:part=CALayer()
            }
            tiles[tile]=part
            layer?.addSublayer(part)
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.inVisibleRect,.activeAlways,.mouseMoved,.mouseEnteredAndExited],owner:self))
    }
    required init?(coder:NSCoder){fatalError()}
    private func droppedApp(_ source:NSDraggingInfo) -> URL? {
        guard page == .security, reviewPage?.allowsDrop == true, !paused, !security.busy,
              let urls = source.draggingPasteboard.readObjects(forClasses:[NSURL.self],
                  options:[.urlReadingFileURLsOnly:true]) as? [URL], GuardReview.accepts(urls) else { return nil }
        return urls.first
    }
    override func draggingEntered(_ source:NSDraggingInfo) -> NSDragOperation {
        droppedApp(source) == nil ? [] : .copy
    }
    override func performDragOperation(_ source:NSDraggingInfo) -> Bool {
        guard let url = droppedApp(source) else { return false }
        act?(.review(.inspect(url)))
        return true
    }
    // The glass compositor stays with AppKit. Each live part gets a small SDR,
    // native-resolution image so QuartzCore can retain the rest unchanged.
    private enum Tile:CaseIterable {
        case display, badge, load, thermal, arc, memory, storage, battery, rates, duplex
        var frame:R {
            switch self {
            case .display: return Overview.display
            case .badge: return R(x:38,y:72,width:32,height:17)
            case .load: return R(x:204,y:88,width:132,height:43)
            case .thermal: return R(x:205,y:128,width:136,height:18)
            case .arc: return R(x:28,y:174,width:76,height:76)
            case .memory: return R(x:28,y:196,width:76,height:39)
            case .storage: return Overview.gauges[1]
            case .battery: return Overview.gauges[2]
            case .rates: return Overview.rates
            case .duplex: return Overview.duplex
            }
        }
    }
    private let displayPlot=PlotLayers(4),networkPlot=PlotLayers()
    private let arc=CAGradientLayer(), arcMask=CAShapeLayer()
    private func updateArc(_ fraction:Double?,_ scale:CGFloat,_ setup:Bool) {
        if setup {
            arc.startPoint=CGPoint(x:0,y:0.5)
            arc.endPoint=CGPoint(x:1,y:0.5)
            arc.colors=[ice.cgColor,iris.cgColor]
            arc.contentsScale=scale
            arcMask.contentsScale=scale
            arcMask.frame=arc.bounds
            arcMask.strokeColor=CGColor(gray:0,alpha:1)
            arcMask.fillColor=nil
            arcMask.lineWidth=5
            arcMask.lineCap = .round
            let path=CGMutablePath()
            path.addArc(center:CGPoint(x:38,y:38),radius:35,startAngle:.pi*0.76,endAngle:.pi*2.24,clockwise:false)
            arcMask.path=path
        }
        arcMask.strokeEnd=min(1,max(0,fraction ?? 0))
    }
    private var tiles=[Tile:CALayer]()
    private var painted:Overview?
    private var paintedHover:R?
    private var hoveredButton:R? {
        guard let b=buttons.first(where:{$0.frame.contains(hover)}),b.command != .info else {return nil}
        return b.frame
    }
    private var displaySpace:CGColorSpace? {
        window?.colorSpace?.cgColorSpace ?? NSScreen.main?.colorSpace?.cgColorSpace ?? CGColorSpace(name:CGColorSpace.sRGB)
    }
    override var wantsUpdateLayer:Bool { true }
    private func paint(_ layer:CALayer,_ rect:R,_ scale:CGFloat,_ drawContent:()->Void) {
        guard rect.width>0,rect.height>0,
              let space=displaySpace,
              let ctx=CGContext(data:nil,width:Int(ceil(rect.width*scale)),height:Int(ceil(rect.height*scale)),
                        bitsPerComponent:8,bytesPerRow:0,space:space,
                        bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return }
        ctx.translateBy(x:0,y:rect.height*scale)
        ctx.scaleBy(x:scale,y:-scale)
        ctx.translateBy(x:-rect.minX,y:-rect.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:true)
        drawContent()
        NSGraphicsContext.restoreGraphicsState()
        if layer.contentsScale != scale { layer.contentsScale=scale }
        layer.contents=ctx.makeImage()
    }
    override func updateLayer() {
        guard let layer else { return }
        let scale=window?.backingScaleFactor ?? 2.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            guard let v=overview, page==nil else {
                if tiles.values.contains(where: { $0.contents != nil }) {
                    for part in tiles.values { part.contents=nil; part.isHidden=true }
                    painted=nil
                }
                paint(layer,bounds,scale) { draw(bounds) }
                return
            }
            let old=painted
            let full=old == nil || layer.contentsScale != scale
            let badge = security.badge + security.level.rawValue
            if full || badge != previousBadge || paintedHover != hoveredButton || old?.model != v.model || old?.status != v.status || old?.paused != v.paused ||
               old?.chip != v.chip || old?.memory.caption != v.memory.caption ||
               old?.caution != v.caution || old?.network != v.network || old?.devices != v.devices || old?.foot != v.foot {
                paint(layer,bounds,scale) {
                    drawHover()
                    drawFixed(v)
                }
            }
            for (tile,part) in tiles {
                if !full {
                    switch tile {
                    case .badge:continue
                    case .arc where old?.memory.fraction == v.memory.fraction,
                         .memory where old?.memory.value == v.memory.value, .storage where old?.storage == v.storage,
                         .battery where old?.battery == v.battery, .rates where old?.down == v.down && old?.up == v.up,
                         .load where old?.load == v.load, .thermal where old?.thermal == v.thermal:
                        continue
                    default:break
                    }
                }
                if full {part.frame=convertToLayer(tile.frame);part.isHidden=false}
                switch tile {
                case .arc:updateArc(v.memory.fraction,scale,full)
                case .display:displayPlot.update(data.history,"mini",scale)
                case .duplex:networkPlot.update(data.history,"duplex",scale)
                default:paint(part,tile.frame,scale) {drawTile(tile,v)}
                }
            }
            previousBadge=badge
            painted=v
            paintedHover=hoveredButton
        }
    }
    override func mouseMoved(with e:NSEvent) {
        let p=convert(e.locationInWindow,from:nil)
        let changed = buttons.first(where:{$0.frame.contains(p)}) !== buttons.first(where:{$0.frame.contains(hover)})
        hover=p;checkFreeze()
        if changed {needsDisplay=true}
        else if (page == .cpu || page == .network) && p.y < 268 {
            setNeedsDisplay(R(x:16,y:51,width:328,height:214))
        }
    }
    override func mouseEntered(with e:NSEvent){mouseMoved(with:e)}
    override func mouseExited(with e:NSEvent) {hover=CGPoint(x:-1,y:-1);checkFreeze();needsDisplay=true}
    func checkFreeze() {
        let focus = (window?.firstResponder as? Hit)?.command
        let focused:Bool
        if case .consumer = focus {focused=true} else {focused=false}
        let stop=detail && [.cpu,.memory,.battery].contains(page) && (focused || R(x:12,y:270,width:336,height:192).contains(hover))
        if stop && frozen == nil && !rows.isEmpty { frozen=rows; needsDisplay=true }
        if !stop && frozen != nil { frozen=nil; rebuild() }
    }
    @objc func hit(_ b:Hit){act?(b.command)}
    func rebuild() {
        var index=0
        func add(_ command:Action,_ frame:R,_ title:String,_ tip:String?=nil) {
            if index==buttons.count {
                let b=Hit(frame:frame)
                b.title=""; b.isBordered=false; b.target=self; b.action=#selector(hit(_:))
                b.focusRingType = .none; b.setButtonType(.momentaryChange)
                buttons.append(b);addSubview(b)
            }
            let b=buttons[index]
            if page == .security && b.command != command && window?.firstResponder === b { window?.makeFirstResponder(nil) }
            b.command=command
            if b.frame != frame { b.frame=frame }
            b.describe(title,tip,command == .page(page ?? .cpu) && page != nil)
            index+=1
        }
        let m=data.m, h=data.h, d=data.d, n=data.n
        if !detail {
            let status = data.status(lowSpace:low)
            let next=Overview(data,status,paused)
            needsDisplay=true
            overview=next
            add(status.page.map(Action.page) ?? .info,R(x:13,y:9,width:248,height:50),status.title+" "+status.note,paused ? "Monitoring paused" : status.note)
            for (i,p) in menuOrder.enumerated() {
                add(.page(p),tileFrame(i),tileLabel(p,next))
            }
            add(.activity,R(x:9,y:421,width:134,height:32),"Open Activity Monitor")
            add(.page(.security),Self.guardBadge,"Security, " + (paused ? "paused" : security.headline), security.message)
            add(.pause,R(x:274,y:15,width:34,height:34),paused ? "Resume":"Pause",paused ? "Resume monitoring":"Pause monitoring")
            add(.settings,R(x:310,y:15,width:34,height:34),"Settings and Quit")
            accessibilitySummary=paused ? "Paused":status.title+" "+status.note
        } else if let page {
            overview=nil
            needsDisplay=true
            add(.back,R(x:10,y:9,width:34,height:34),reviewPage?.backLabel ?? "Close detail")
            switch page {
            case .cpu,.memory,.battery:
                let summary:String
                if page == .cpu {
                    summary="User \(percent(m.user)), system \(percent(m.system)). Core sensor mean \(temp(h.cpuTemp)). Thermal state \(h.thermal)."
                } else if page == .battery {
                    summary="\(h.power), \(h.source). \(h.cycles.map(String.init) ?? "—") cycles. Maximum capacity \(percent(h.capacity.map(Double.init))). Raw \(percent(h.rawCapacity,precise:true)). Battery \(temp(h.batteryTemp))."
                } else {
                    summary="Active \(bytes(m.active,ram:true)), wired \(bytes(m.wired,ram:true)), compressed \(bytes(m.compressed,ram:true)). Other includes free and reclaimable pages. Pressure \(m.pressure). Swap \(bytes(m.swap,ram:true))."
                }
                accessibilitySummary=summary
                add(.info,R(x:12,y:50,width:336,height:145),summary,"About these readings")
                for (i,r) in rows.enumerated() {
                    add(.consumer(i),R(x:12,y:295+33*CGFloat(i),width:336,height:33),r.name+" "+usage(r.value),r.breakdown.prefix(10).joined(separator:"\n"))
                }
            case .network:
                accessibilitySummary="\(n.name), \(n.interface). Download \(rate(n.down)), upload \(rate(n.up)). \(bytes(n.received)) received, \(bytes(n.sent)) sent."
                if n.name.contains("Wi-Fi") && n.ssid == nil {add(.location,R(x:234,y:54,width:108,height:32),"Wi-Fi name access")}
                add(.speed,R(x:18,y:343,width:324,height:34),testing ? "Cancel speed test":"Test network speed")
            case .disk:
                accessibilitySummary="\(d.name), \(bytes(d.free)) free of \(bytes(d.total)). \(bytes(d.important)) available for important usage. SSD \(temp(h.ssdTemp)). Wear \(percent(h.wear.map(Double.init)))."
                add(.info,R(x:12,y:50,width:336,height:145),accessibilitySummary,"Available for important use can include space macOS expects to reclaim.")
                add(.scan,R(x:201,y:276,width:141,height:32),scanning ? "Cancel analysis":"Choose folders to analyze")
            case .security: buildSecurity(add)
            case .devices:
                accessibilitySummary="\(d.devices.count) connected devices"
                for (i,device) in d.devices.enumerated() {
                    add(.device(i),R(x:12,y:55+75*CGFloat(i),width:336,height:73),"\(device.name), \(device.kind), \(device.free.map{bytes($0)+" free"} ?? percent(device.charge.map(Double.init)))")
                }
            }
        }
        while buttons.count>index { buttons.removeLast().removeFromSuperview() }
        if accessibilityLabel() != accessibilitySummary { setAccessibilityLabel(accessibilitySummary) }
    }
    func tileFrame(_ i:Int)->R {
        switch menuOrder[i] {
        case .cpu: return R(x:9,y:60,width:342,height:104)
        case .memory,.disk,.battery: return Overview.gauges[i-1]
        case .network: return Overview.networkRow
        case .devices: return Overview.deviceRow
        case .security: return Self.guardBadge
        }
    }
    private func tileLabel(_ page:Page,_ v:Overview)->String {
        let m=data.m, h=data.h, d=data.d
        switch page {
        case .disk:return d.name+", "+v.storage.value+", Free of "+bytes(d.total)
        case .memory:
            let value="Memory, "+m.pressure+", Pressure   ·   "+String(m.total/1073741824)+" GiB"
            return m.hasVM ? value+", "+v.memory.value+" used":value
        case .cpu:return "CPU, "+v.load+", "+h.thermal+(h.cpuTemp == nil ? "" : "   ·   "+temp(h.cpuTemp))
        case .battery:return "Battery, "+v.battery.value+", "+h.power
        case .network:return v.network+", "+v.down+", "+v.up
        case .security:return "Security, " + security.headline
        case .devices:return "Devices, "+String(d.devices.count)+", "+(d.devices.first?.name ?? "None connected")
        }
    }
    func usage(_ value:Double)->String {
        switch page {
        case .memory:return bytes(UInt64(value),ram:true)
        case .cpu:return percent(value,precise:true)
        default:return String(format:"%.2f W",value)
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance();painted=nil;needsDisplay=true
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        painted=nil
        needsDisplay=true
    }
    private func drawHover() {
        if let r=hoveredButton { box(r,tint,12) }
    }
    override func draw(_ dirtyRect:NSRect) {
        if page == .security { drawReviewBacking() }
        drawHover()
        if let page {
            box(R(x:12,y:11,width:30,height:30),page == .security ? reviewControl : tint,15)
            sf("chevron.left",19,18,16,ink)
            let title=page == .cpu ? data.m.chip : page == .disk ? data.d.name : page == .devices ? "Connected Devices":page.title
            label(reviewPage?.title ?? title,52,16,256,15,ink,.semibold,.center)
            if paused && reviewPage == nil {sf("pause.fill",318,19,14,muted)}
            switch page {
            case .cpu,.battery,.memory: drawStats(page)
            case .network: drawNetwork()
            case .disk: drawDisk()
            case .devices: drawDevices()
            case .security: drawSecurity()
            }
        } else { drawOverview() }
    }
    func drawOverview() {
        let v=overview ?? Overview(data,data.status(lowSpace:low),paused)
        drawFixed(v)
        for tile in Tile.allCases { drawTile(tile,v) }
    }
    private func drawFixed(_ v:Overview) {
        label(v.model,20,12,240,17,ink,.semibold)
        box(R(x:21,y:40,width:7,height:7),v.caution ? gold:mint,3.5)
        label(v.status,34,36,230,12,sub)
        for x in [274.0,310.0] {box(R(x:x,y:15,width:32,height:32),tint,16)}
        sf(v.paused ? "play.fill":"pause.fill",283,24,14,ink)
        sf("gearshape",316,21,20,ink)
        laptop()
        label(v.chip,205,72,136,13,sub,.medium)
        sf("chevron.right",330,105,11,sub)
        dialTrack(66)
        label("RAM used",12,249,108,13,ink,.medium,.center)
        label(v.memory.caption,12,268,108,12,sub,.regular,.center)

        line(300)
        sf(v.network=="Wi-Fi" ? "wifi":"network",19,314,20,ink)
        label(v.network,46,315,136,13,ink,.medium)
        sf("chevron.right",330,331,10,sub)
        line(369)
        sf("externaldrive.fill",19,382,20,ink)
        label("Devices",46,383,91,13,ink,.medium)
        label(v.devices,132,384,185,12,sub,.regular,.right)
        sf("chevron.right",330,386,10,sub)
        line(416)
        label("Activity Monitor",20,430,122,13,ink)
        sf("arrow.up.right",122,432,12,sub)
        drawGuardBadge()
        label(v.foot,252,431,89,12,sub,.regular,.right)
    }
    private func drawTile(_ tile:Tile,_ v:Overview) {
        func gauge(_ g:Overview.Gauge,_ start:Color,_ end:Color,_ name:String) {
            dial(tile.frame.midX,g.fraction,start,end,name,g.value,g.caption)
        }
        switch tile {
        case .display:screen(data.history)
        case .badge:
            box(R(x:38,y:72,width:32,height:16),Color(0x041227,0.56),6)
            label("CPU",38,74,32,10,Color.white,.medium,.center)
        case .load:label(v.load,204,88,132,29,ink,.regular,numeric:true)
        case .thermal:label(v.thermal,205,128,136,12,sub)
        case .arc:dialValue(66,v.memory.fraction,ice,iris)
        case .memory:dialLabel(66,v.memory.value)
        case .storage:gauge(v.storage,Color.systemPurple,Color.systemPink,"Free space")
        case .battery:gauge(v.battery,Color.systemTeal,mint,"Battery")
        case .rates:
            label(v.down,20,340,107,12,ink,.regular,numeric:true)
            label(v.up,127,340,103,12,ink,.regular,numeric:true)
        case .duplex:plot(Overview.duplex,history:data.history,key:"duplex")
        }
    }
}
