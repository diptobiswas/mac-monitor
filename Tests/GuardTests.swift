import AppKit

func guardFixture() -> GuardState {
    var state = GuardState()
    let rows = [
        GuardCheck("xprotect","XProtect",.pass,"Scans enabled",""),
        GuardCheck("gatekeeper","Gatekeeper",.pass,"On",""),
        GuardCheck("sip","System integrity",.pass,"On",""),
        GuardCheck("systemVolume","System volume",.pass,"On",""),
        GuardCheck("filevault","FileVault",.pass,"On",""),
        GuardCheck("firewall","Firewall",.pass,"On",""),
        GuardCheck("remediator","XProtect Remediator",.pass,"Apple signed",""),
        GuardCheck("active","Running apps",.pass,"8 valid",""),
        GuardCheck("startup","Startup jobs",.info,"29 unchanged",""),
        GuardCheck("startup.permissions","Startup permissions",.pass,"As expected",""),
        GuardCheck("listeners","Listening services",.review,"1 new of 15",""),
        GuardCheck("sharing","Remote access",.pass,"None seen",""),
        GuardCheck("wifi","Wi-Fi encryption",.unknown,"Unavailable",""),
        GuardCheck("proxy","System proxies",.pass,"None seen","")
    ]
    for _ in 0..<6 { state.apply(GuardReport(checks:Array(rows.prefix(10))),selected:false) }
    state.apply(GuardReport(checks:rows),selected:false)
    return state
}

func testGuard() {
    testProtectionChecks()
    testStartupChecks()
    testServiceChecks()
    testActiveChecks()
    testMalwareChecks()
    precondition(GuardProxy.evaluate(nil).level == .unknown)
    precondition(GuardProxy.evaluate(["HTTPEnable":"yes"]).level == .unknown)
    precondition(GuardProxy.evaluate(["HTTPEnable":0]).level == .pass)
    let proxy = GuardProxy.evaluate(["ProxyAutoConfigEnable":1, "ProxyAutoConfigURLString":"private"])
    precondition(proxy.level == .review && !proxy.detail.contains("private"))
    precondition(GuardCommand.run("/usr/bin/false",[]) == nil)
    precondition(GuardCommand.run("/bin/sleep",["2"],timeout:0.05) == nil)
    precondition(GuardCommand.run("/usr/bin/yes",[]) == nil)
    precondition(GuardCommand.run("/tmp/other",[]) == nil)
    precondition(GuardCommand.run("/bin/echo",["a b"]) == "a b")
    var state = guardFixture()
    let bytes = try! JSONEncoder().encode(PanelFrame.security(state))
    guard case .security(let copy) = try! JSONDecoder().decode(PanelFrame.self,from:bytes) else { fatalError() }
    precondition(copy == state && state.reviews == 1 && state.gaps == 1 && state.level == .review)
    state.apply(nil, selected:false)
    precondition(state.failed && state.stale && state.reviews == 1)
    state.apply(GuardReport(checks:[state.checks[12]]),selected:false)
    precondition(state.level == .unknown && !state.stale)
    let good = GuardReport(checks:[GuardCheck("good","Fixture",.pass,"On","")])
    state.apply(good,selected:false,now:Date().addingTimeInterval(-2000))
    precondition(state.level == .unknown && state.stale)
    for _ in 0..<15 { state.apply(good,selected:false) }
    precondition(state.level == .pass && state.moments.count == 12)
    let stamp = state.checkedAt
    state.apply(nil,selected:true)
    precondition(state.checkedAt == stamp && state.level == .unknown)
    state.apply(GuardReport(checks:[GuardCheck("fixture","Fixture",.alert,"Alert","")]),selected:true)
    precondition(state.level == .alert && state.reviews == 1)
    let surface = Surface()
    surface.page = .security
    for value in [GuardState(),state,guardFixture()] {
        surface.security=value
        surface.setFrameSize(NSSize(width:360,height:Surface.height(.security,value.rows.count)))
        surface.rebuild()
        surface.updateLayer()
        for (i,button) in surface.buttons.enumerated() {
            precondition(surface.bounds.contains(button.frame))
            precondition(surface.buttons.dropFirst(i+1).allSatisfy { !$0.frame.intersects(button.frame) })
        }
        precondition(surface.buttons.count == value.rows.count+6)
    }
    print("Passed Apple protection, app signatures, launch items, services, proxy, stale state, IPC and security layout checks")
}

// Independent defaults domain. Only simulated baselines are modified. Read the
// actual machine through the same isolated executable and pipes as the release.
func verifyGuardWatch() {
    let id = "guard.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName:id)!
    // URL may shorten /private/var to the /var symlink. The real watcher
    // rejects symlinks at any level, including the temporary root.
    let canonical = realpath(FileManager.default.temporaryDirectory.path,nil)!
    let folder = URL(fileURLWithPath:String(cString:canonical),isDirectory:true).appendingPathComponent(id)
    free(canonical)
    try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
    let key = "guard.v1.startup"
    var marker = StartupChecks.run(previous:nil).inventory!
    let changeKey = marker.keys.sorted().first!
    marker[changeKey] = "fixture"
    marker["fixture"] = "fixture"
    defaults.set(marker, forKey:key)
    var step = 0
    var watch: GuardWatch!
    watch = GuardWatch(defaults:defaults) { state in
        if state.busy { return }
        precondition(!state.failed)
        DispatchQueue.main.async {
            let checks = state.checks
            switch step {
            case 0:
                precondition(checks.count == 14 && Set(checks.map(\.id)).count == checks.count)
                precondition(checks.first(where:{$0.id=="startup"})?.level == .review)
                let time = state.checkedAt!
                precondition(!watch.accept(GuardDecision(id:"startup",key:"removed",date:time.addingTimeInterval(-1))))
                precondition(!watch.accept(GuardDecision(id:"startup",key:"other",date:time)))
                precondition(defaults.dictionary(forKey:key) as? GuardInventory == marker)
                step = 10
                precondition(watch.accept(GuardDecision(id:"startup",key:changeKey,date:time)))
            case 10:
                let now = defaults.dictionary(forKey:key) as! GuardInventory
                precondition(now[changeKey] != "fixture" && now["fixture"] == "fixture")
                precondition(checks.first(where:{$0.id=="startup"})?.level == .review)
                precondition(!watch.undo(UUID()))
                step = 11
                precondition(watch.undo(state.receipt!.token))
            case 11:
                precondition(state.receipt == nil && defaults.dictionary(forKey:key) as? GuardInventory == marker)
                step = 12
                precondition(watch.accept(GuardDecision(id:"startup",key:"removed",date:state.checkedAt!)))
            case 12:
                let now = defaults.dictionary(forKey:key) as! GuardInventory
                precondition(now["fixture"] == nil && now[changeKey] == "fixture")
                step = 1
                precondition(watch.accept(GuardDecision(id:"startup",key:changeKey,date:state.checkedAt!)))
            case 1:
                precondition(checks.first(where:{$0.id=="startup"})?.level != .review)
                precondition(defaults.dictionary(forKey:key) as? GuardInventory != marker)
                print("Actual worker",checks.map { $0.id + "=" + $0.level.rawValue }.joined(separator:" "))
                step = 2
                watch.check(URL(fileURLWithPath:"/System/Applications/Calculator.app"))
            case 2:
                precondition(state.selection.first?.level == .pass && state.selectedAt != nil)
                step = 3
                watch.clearSelection()
            case 3:
                precondition(state.selection.isEmpty)
                step = 4
                try! Data("fixture".utf8).write(to:folder.appendingPathComponent("change.txt"))
            case 4:
                precondition(state.moments.count == 7)
                step = 5
                watch.check()
                precondition(watch.state.busy)
                watch.setActive(false)
            default:
                precondition(!watch.state.busy)
                watch.check()
                precondition(!watch.state.busy)
                try? FileManager.default.removeItem(at:folder)
                defaults.removePersistentDomain(forName:id)
                print("Passed automatic worker, stale revision refusal, independent changes, undo, app inspection, clear, directory event, cancel and pause")
                exit(0)
            }
        }
    }
    watch.observeFixture(folder)
    watch.setActive(true)
    DispatchQueue.main.asyncAfter(deadline:.now()+60) { fatalError("Security worker timed out") }
}
