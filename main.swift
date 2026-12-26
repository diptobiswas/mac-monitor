import AppKit
import IOKit.ps
import CoreLocation
import ServiceManagement
import UserNotifications
import os

final class App:NSObject,NSApplicationDelegate {
    let monitor=Monitor(), scan=FolderScan(), speed=SpeedTest()
    let defaults=UserDefaults.standard
    var item:NSStatusItem?
    var primary:Panel?
    var remote: PanelOutput?
    var renderer: Process?
    var parentLink: PanelInput?
    var menuAnchor: NSRect?
    var pinnedOpen=false, menuOnly=false
    #if VERIFY
    var checkingPanel=false
    var checkFrame: ((Page?,Double,Int,Int)->Void)?
    #endif
    var opened:Bool {primary != nil || remote != nil}
    var page:Page?
    var current=Snapshot()
    var security = GuardState()
    var review = GuardReview()
    var inspectionOrigin: GuardReview?
    var holdReview = false
    var watch: GuardWatch?
    var paused=false, sleeping=false, modal=false
    var panelPreferences: PanelPreferences?
    var quiet:Bool {panelPreferences?.quiet ?? defaults.bool(forKey:"quiet")}
    var low:Int {panelPreferences?.low ?? defaults.integer(forKey:"low")}
    var scanning=false, testing=false
    var analysis:Analysis?, speedResult:String?
    var globalMonitor:Any?, localMonitor:Any?
    var location:CLLocationManager?
    var lastAlert:String?
    var pressure:DispatchSourceMemoryPressure?
    var lastWarningAt:Date?
    var lastWarning:String?
    var simulated=false
    let log=OSLog(subsystem:"io.github.diptobiswas.macmonitor",category:.pointsOfInterest)

    // A 16 pt template drawn at the display's native scale avoids loading a
    // symbol catalogue and font caches just to show the resident ECG trace.
    static func menuImage(paused: Bool, review: Bool = false) -> NSImage {
        let icon = NSImage(size:NSSize(width:16,height:16), flipped:true) { _ in
            NSColor.black.setStroke()
            if paused {
                let ring=NSBezierPath(ovalIn:NSRect(x:1.5,y:1.5,width:13,height:13))
                ring.lineWidth=1.2
                ring.stroke()
                let bars=NSBezierPath()
                bars.lineWidth=1.7
                bars.lineCapStyle = .round
                for x:CGFloat in [6.25,9.75] {
                    bars.move(to:CGPoint(x:x,y:5.5))
                    bars.line(to:CGPoint(x:x,y:10.5))
                }
                bars.stroke()
            } else {
                let pulse=NSBezierPath()
                pulse.lineWidth=1.22
                pulse.lineJoinStyle = .round
                pulse.lineCapStyle = .round
                pulse.move(to:CGPoint(x:1.75,y:8.75))
                for (x,y) in [(4.65,8.75),(6.2,2.25),(8.2,13.8),(10.4,5.3),(11.45,8.75),(14.25,8.75)] {
                    pulse.line(to:CGPoint(x:x,y:y))
                }
                pulse.stroke()
                if review {
                    NSColor.black.setFill()
                    NSBezierPath(ovalIn:NSRect(x:11.5,y:0.5,width:4,height:4)).fill()
                }
            }
            return true
        }
        icon.isTemplate=true
        icon.accessibilityDescription=paused ? "Mac Monitor paused":"Mac Monitor"
        return icon
    }

    func applicationDidFinishLaunching(_ note:Notification) {
        defaults.register(defaults:["low":10])
        if CommandLine.arguments.contains("--dashboard") {
            #if VERIFY
            simulated = CommandLine.arguments.contains("--offscreen")
            #endif
            runRenderer()
            return
        }
        #if VERIFY
        if CommandLine.arguments.contains("--verify-security") { verifyGuardWatch(); return }
        if CommandLine.arguments.contains("--verify-glass") { verifyReviewGlass(self); return }
        if CommandLine.arguments.contains("--retention") { verifyRetention(self); return }
        if CommandLine.arguments.contains("--verify") { verify(self);return }
        #endif
        if defaults.bool(forKey:"notify.security") { UNUserNotificationCenter.current().delegate = self }
        let status=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item=status
        let b=status.button!
        // This window contains only an alpha template. Avoid building a set of
        // wide-gamut transforms for menu selection. Panels keep the display profile.
        b.window?.colorSpace = .deviceRGB
        b.image=Self.menuImage(paused:false)
        b.toolTip="Mac Monitor · Option-click to keep open"
        b.target=self; b.action=#selector(toggle)
        b.sendAction(on:[.leftMouseDown,.rightMouseUp])
        let workspace=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification,NSWorkspace.didUnmountNotification,NSWorkspace.didRenameVolumeNotification] {
            workspace.addObserver(forName:name,object:nil,queue:.main){ [weak self] _ in self?.monitor.event(storage:true) }
        }
        workspace.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main){[weak self] _ in
            self?.watch?.setActive(false);self?.sleeping=true;self?.dismiss();self?.cancelJobs()
        }
        workspace.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main){[weak self] _ in
            self?.sleeping=false;self?.watch?.setActive(self?.paused == false);self?.configure()
        }
        workspace.addObserver(forName:NSWorkspace.activeSpaceDidChangeNotification,object:nil,queue:.main){[weak self] _ in self?.dismiss()}
        NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self] _ in self?.dismiss()}
        _ = ProcessInfo.processInfo.thermalState
        NotificationCenter.default.addObserver(forName:ProcessInfo.thermalStateDidChangeNotification,object:nil,queue:.main){[weak self] _ in self?.monitor.event()}
        if let source=IOPSNotificationCreateRunLoopSource({ context in
            guard let context else{return}
            Unmanaged<App>.fromOpaque(context).takeUnretainedValue().monitor.event()
        },Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        }
        pressure=DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical,.normal],queue:.main)
        pressure?.setEventHandler { [weak self] in releaseIcons(); self?.monitor.event() }
        pressure?.resume()
        watch = GuardWatch(defaults: defaults) { [weak self] in self?.securityUpdate($0) }
        monitor.pathChanged = { [weak self] in self?.watch?.event() }
        watch?.setActive(true)
        listen()
        configure()
        if CommandLine.arguments.contains("--pin") {
            DispatchQueue.main.async { self.presentPanel(pinned:true) }
        }
    }
    func listen(){
        monitor.update={ [weak self] value in
            guard let self else{return}
            let count=self.current.d.devices.count
            self.current=value
            if self.opened {
                if self.page == .devices && count != value.d.devices.count {self.layout(reset:false)}
                self.refresh()
            }
            if !self.simulated {self.checkAlert()}
        }
    }
    func checkAlert(){
        let s=current.status(lowSpace:low)
        if !s.warning {lastWarning=nil;lastWarningAt=nil;lastAlert=nil;return}
        guard let p=s.page,defaults.bool(forKey:"notify."+p.rawValue) else{return}
        if lastWarning != s.title {lastWarning=s.title;lastWarningAt=Date()}
        guard s.title != lastAlert, s.title.hasPrefix("Critical") || current.h.thermal == "Critical" || Date().timeIntervalSince(lastWarningAt ?? Date())>=20 else{return}
        lastAlert=s.title
        let body=UNMutableNotificationContent()
        body.title=s.title;body.body=s.note
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:"warning."+p.rawValue,content:body,trigger:nil))
    }
    func configure() {
        if let parentLink {
            parentLink.send(.page(page))
            return
        }
        monitor.configure(open:opened,page:page,paused:paused || sleeping,quiet:quiet,separatePanel:remote != nil)
    }
    @objc func toggle() {
        if opened {dismiss();return}
        presentPanel(settings:NSApp.currentEvent?.type == .rightMouseUp,
                     pinned:NSApp.currentEvent?.modifierFlags.contains(.option) == true)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if !opened && parentLink == nil {presentPanel()}
        return true
    }
    func panel()->Panel {
        let p=Panel()
        p.surface.act={ [weak self] in self?.perform($0) }
        return p
    }
    func show() {
        guard !opened else{return}
        os_signpost(.begin,log:log,name:"Show")
        primary=panel()
        layout(reset:true)
        refresh()
        if !simulated {
            primary?.makeKeyAndOrderFront(nil)
            item?.button?.highlight(true)
            globalMonitor=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]){[weak self] _ in
                guard let self, !self.modal, !self.pinnedOpen else {return}
                if self.page == .security && (self.holdReview || self.review.screen == .picker) { return }
                if let anchor=self.menuAnchor, anchor.contains(NSEvent.mouseLocation) {return}
                self.dismiss()
            }
            localMonitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown]){[weak self] event in
                guard let self, !self.modal else{return event}
                if event.type == .keyDown {
                    if event.keyCode==53 || (event.keyCode==123 && self.page != nil) {
                        if self.page != nil {self.goBack()} else {self.dismiss()}
                        return nil
                    }
                    if event.keyCode==48 {
                        let panels=[self.primary]
                        let list=panels.compactMap{$0}.flatMap{$0.surface.buttons}
                        let backwards=event.modifierFlags.contains(.shift)
                        let index=list.firstIndex(where:{$0.window?.firstResponder === $0 && $0.window?.isKeyWindow == true}) ?? (backwards ? 0 : -1)
                        if !list.isEmpty {
                            let next=list[(index+(backwards ? -1:1)+list.count)%list.count]
                            next.window?.makeKey();next.window?.makeFirstResponder(next);next.scrollToVisible(next.bounds)
                        }
                        return nil
                    }
                    if [36,49].contains(event.keyCode),let hit=event.window?.firstResponder as? Hit {
                        self.perform(hit.command);return nil
                    }
                }
                return event
            }
        }
        // The resident sampler already switched cadence on the initiating click.
        if parentLink == nil {configure()}
        os_signpost(.end,log:log,name:"Show")
    }
    func layout(reset:Bool) {
        let button=item?.button
        let origin=(menuAnchor ?? button.flatMap{$0.window?.convertToScreen($0.convert($0.bounds,to:nil))}).flatMap { $0.isEmpty ? nil : $0 }
        let target = origin.flatMap { bounds in NSScreen.screens.first { $0.frame.intersects(bounds) } }
        let screen=target ?? button?.window?.screen ?? NSScreen.main!
        let frame=screen.visibleFrame
        let x = pinnedOpen ? frame.minX+Surface.width/2+12 : (origin?.midX ?? frame.maxX-60)
        let anchor=CGPoint(x:x,y:origin?.minY ?? frame.maxY)
        var sheet = page == .security ? ReviewPage.make(review,security,paused,pinnedOpen ? nil : holdReview) : nil
        if inspectionOrigin != nil { sheet?.backLabel = "Back to review" }
        primary?.surface.reviewPage = sheet
        primary?.surface.reviewDirty = true
        let height=sheet?.height ?? Surface.height(page,page == .security ? security.rows.count : current.d.devices.count)
        let placement=Placement(usable:frame,anchor:anchor,height:height)
        primary?.place(placement.frame,height,reset:reset)
    }
    func select(_ target:Page?) {
        guard target != page else {return}
        os_signpost(.begin,log:log,name:"Select")
        primary?.makeFirstResponder(nil)
        review = GuardReview()
        inspectionOrigin = nil
        holdReview = false
        page=target
        if target == nil {releaseIcons()}
        layout(reset:true); refresh()
        if !simulated { primary?.makeKeyAndOrderFront(nil) }
        configure()
        os_signpost(.end,log:log,name:"Select")
    }
    func dismiss() {
        if remote != nil { closePanel();return }
        if let parentLink {
            primary?.orderOut(nil)
            parentLink.send(.closed)
            parentLink.drain()
            exit(0)
        }
        if let globalMonitor {NSEvent.removeMonitor(globalMonitor);self.globalMonitor=nil}
        if let localMonitor {NSEvent.removeMonitor(localMonitor);self.localMonitor=nil}
        primary?.orderOut(nil)
        primary=nil;page=nil;review=GuardReview();holdReview=false;inspectionOrigin=nil
        item?.button?.highlight(false)
        releaseIcons(); configure()
        // Release freed panel backing allocations after the closing event drains.
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { [weak self] in
            guard self?.opened == false else {return}
            DispatchQueue.global(qos:.utility).async { _ = malloc_zone_pressure_relief(nil,0) }
        }
    }
    func refresh(){
        if remote != nil {sendFrame();return}
        if let panel=primary {
            let v=panel.surface
            v.data=current
            if page == .security && !v.reviewDirty {
                if v.paused != paused || v.securityWasStale != security.stale {
                    review.confirmation = nil
                    layout(reset:false)
                } else if v.page == page && v.security == security { return }
            }
            v.reviewDirty = false
            v.security=security
            v.securityWasStale=security.stale
            v.page=page;v.paused=paused;v.low=low;v.quiet=quiet
            v.analysis=analysis;v.scanning=scanning;v.testing=testing;v.speedResult=speedResult
            v.rebuild()
        }
    }
    func cancelJobs() {
        scan.cancel();scanning=false
        speed.cancel();testing=false
    }
    func confirm(_ title:String,_ copy:String,_ button:String?=nil)->Bool {
        modal=true;defer{modal=false}
        let a=NSAlert();a.messageText=title;a.informativeText=copy
        a.addButton(withTitle:button ?? "Done")
        if button != nil {a.addButton(withTitle:"Cancel")}
        return a.runModal() == .alertFirstButtonReturn
    }
    func runSpeedTest(start: Bool) {
        // The test might have completed between a click in the other process
        // and delivery here. A late cancel must never spend bandwidth.
        guard start != testing else {return}
        if !start {speed.cancel();return}
        guard !paused else {return}
        testing=true;refresh()
        speed.start { [weak self] text in
            self?.testing=false;self?.speedResult=text;self?.refresh()
        }
    }
    func analyze(_ roots:[URL]) {
        if scanning || roots.isEmpty {scan.cancel();scanning=false;refresh();return}
        guard !paused else {return}
        scanning=true;refresh()
        scan.start(roots:roots){ [weak self] result in
            self?.analysis=result;self?.scanning=false;self?.refresh()
        }
    }
    func perform(_ action:Action){
        switch action {
        case .guardRefresh,.guardInspect,.guardRow,.guardHistory,.guardPrivacy,.review: guardAction(action)
        case .page(let p):select(page == p ? nil:p)
        case .back:goBack()
        case .settings:settings()
        case .activity:
            if let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.ActivityMonitor"){NSWorkspace.shared.open(url);dismiss()}
        case .pause:
            if let parentLink {parentLink.send(.pause);return}
            paused.toggle()
            if paused {cancelJobs()}
            watch?.setActive(!paused && !sleeping)
            item?.button?.image=Self.menuImage(paused:paused,review:security.level.needsReview || security.failed)
            item?.button?.toolTip = paused ? "Mac Monitor paused" : "Mac Monitor · Security · " + security.headline
            configure();refresh()
        case .speed:
            if testing {
                if let parentLink {parentLink.send(.speed(false))} else {runSpeedTest(start:false)}
                return
            }
            if paused { _=confirm("Monitoring paused","Resume before testing the connection.");return }
            guard confirm("Run a network test?","Apple’s networkQuality will upload and download for up to 15 seconds. It can use several GB of data and slow other apps.","Start test") else{return}
            if let parentLink {parentLink.send(.speed(true))} else {runSpeedTest(start:true)}
        case .scan:
            if scanning {
                if let parentLink {parentLink.send(.folders([]))} else {analyze([])}
                return
            }
            if paused { _=confirm("Monitoring paused","Resume before analyzing folders.");return }
            let picker=NSOpenPanel()
            picker.canChooseFiles=false;picker.canChooseDirectories=true;picker.allowsMultipleSelection=true
            picker.prompt="Analyze";picker.message="Count allocated space in selected folders. Shared APFS blocks may appear more than once."
            modal=true;defer{modal=false}
            guard picker.runModal() == .OK else{return}
            if let parentLink {parentLink.send(.folders(picker.urls))} else {analyze(picker.urls)}
        case .location:
            let manager=CLLocationManager();location=manager
            if manager.authorizationStatus == .notDetermined {manager.requestWhenInUseAuthorization()}
            else { _=confirm("Wi-Fi name unavailable","Check Location Services for Mac Monitor in System Settings → Privacy & Security. Traffic monitoring works without location.") }
        case .consumer(let i):
            guard let rows=primary?.surface.rows,rows.indices.contains(i) else{return}
            let row=rows[i]
            let extra=row.breakdown.count>16 ? "\n\n+ \(row.breakdown.count-16) more":""
            _=confirm(row.name,row.breakdown.prefix(16).joined(separator:"\n")+extra)
        case .device(let i):
            guard current.d.devices.indices.contains(i) else{return}
            let d=current.d.devices[i]
            if let url=d.url {NSWorkspace.shared.open(url);dismiss()}
            else {_=confirm(d.name,d.kind+"  ·  "+percent(d.charge.map(Double.init)))}
        case .info:
            if page == .security { guardAction(.info); return }
            if page == nil {
                let state=current.status(lowSpace:low)
                _=confirm(paused ? "Monitoring paused":state.title, state.note+"\n\nMac Monitor tracks thermal and memory pressure, battery and free space. Storage alerts begin below \(low)% free. CPU and network history samples every five seconds when closed unless paused.")
                return
            }
            let detail:String
            switch page {
            case .memory:detail="The ring adds active, wired and physically compressed pages. Other includes free and reclaimable pages. macOS pressure also reflects paging activity."
            case .cpu:detail="User includes nice time. Shares are percentages of total CPU capacity. The temperature is the mean of ten M1 Pro sensors when available. macOS thermal state determines warnings."
            case .battery:detail="Maximum capacity is the macOS estimate. Raw compares the pack’s full capacity with its design value. Watts estimate recent process energy from macOS counters."
            default:detail="Important usage includes space macOS may reclaim. SSD endurance used is a wear indicator, not a prediction of remaining life."
            }
            _=confirm(page?.title ?? "Mac Monitor",detail)
        }
    }
    func settings() {
        let menu=NSMenu()
        func add(_ text:String,_ code:String,_ checked:Bool=false){
            let entry=menu.addItem(withTitle:text,action:#selector(setting(_:)),keyEquivalent:"")
            entry.target=self;entry.representedObject=code;entry.state=checked ? .on:.off
        }
        add("Launch at login","login",SMAppService.mainApp.status == .enabled)
        add("Pause history when closed","quiet",quiet)
        add("Read CPU temperature","smc",!defaults.bool(forKey:"disableSMC"))
        menu.addItem(.separator())
        menu.addItem(withTitle:"Low space threshold",action:nil,keyEquivalent:"")
        for n in [5,10,15,20] {add("\(n)% free","low.\(n)",low==n)}
        menu.addItem(.separator())
        menu.addItem(withTitle:"Notifications",action:nil,keyEquivalent:"")
        for (p,t) in [(Page.cpu,"Thermal pressure"),(.memory,"Memory pressure"),(.disk,"Low space or SSD warning"),(.battery,"Low battery"),(.security,"Security review")]{
            let code="notify."+p.rawValue;add(t,code,defaults.bool(forKey:code))
        }
        menu.addItem(.separator())
        add("Quit Mac Monitor","quit")
        modal=true;defer{modal=false}
        if let view=primary?.surface {menu.popUp(positioning:nil,at:NSPoint(x:146,y:42),in:view)}
        else {menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)}
    }
    @objc func setting(_ sender:NSMenuItem) {
        guard let code=sender.representedObject as? String else{return}
        if let parentLink {
            parentLink.send(code == "quit" ? .quit : .setting(code))
            return
        }
        applySetting(code)
    }
    func applySetting(_ code:String) {
        switch code {
        case "login":
            do {
                if SMAppService.mainApp.status == .enabled {try SMAppService.mainApp.unregister()}
                else {try SMAppService.mainApp.register()}
                if SMAppService.mainApp.status == .requiresApproval {SMAppService.openSystemSettingsLoginItems()}
            } catch { _=confirm("Login item unavailable",error.localizedDescription) }
        case "quit":cancelJobs();NSApp.terminate(nil)
        case "quiet":defaults.set(!quiet,forKey:"quiet")
        case "smc":defaults.set(!defaults.bool(forKey:"disableSMC"),forKey:"disableSMC")
        default:
            if code.hasPrefix("low."), let value=Int(code.dropFirst(4)){defaults.set(value,forKey:"low")}
            if code.hasPrefix("notify.") {
                if defaults.bool(forKey:code){defaults.set(false,forKey:code)}
                else {
                    UNUserNotificationCenter.current().requestAuthorization(options:[.alert]){ ok,_ in
                        DispatchQueue.main.async {
                            if ok {
                                self.defaults.set(true,forKey:code)
                                if code == "notify.security" { UNUserNotificationCenter.current().delegate = self }
                            }
                            else { _=self.confirm("Notifications disabled","Allow Mac Monitor notifications in System Settings to enable this alert.") }
                        }
                    }
                }
            }
        }
        configure();refresh()
    }
    func applicationWillTerminate(_ notification:Notification){watch?.setActive(false);closePanel();cancelJobs()}
}
if CommandLine.arguments.dropFirst().first == "--security-worker" { GuardReport.worker() }
let app=NSApplication.shared
let delegate=App()
app.delegate=delegate
app.setActivationPolicy(.accessory)
app.run()
