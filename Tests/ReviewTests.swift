import AppKit
import CryptoKit

// Opt-in WindowServer proof. Never part of the hidden suite or the release.
// Capture this test panel only, using simulated data and per-window appearance.
func verifyReviewGlass(_ app:App) {
    let directory = URL(fileURLWithPath:CommandLine.arguments.last!,isDirectory:true)
    let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
    app.simulated = true
    app.security = guardFixture()
    app.security.availableBaselines = ["listeners"]
    app.security.checks[10].entries = [
        GuardEntry(key:"one",title:"Example · TCP 8080",note:"PID 1234\nJob · com.example.station"),
        GuardEntry(key:"two",title:"LongName." + String(repeating:"Example",count:9),note:"PID 5678")
    ]
    app.show()
    let panel = app.primary!
    app.select(.security)
    let appearances:[NSAppearance.Name] = [.aqua,.darkAqua,.accessibilityHighContrastAqua,.accessibilityHighContrastDarkAqua]
    func capture(_ step:Int) {
        guard foreground == NSWorkspace.shared.frontmostApplication?.processIdentifier else { exit(3) }
        guard step < appearances.count else { panel.orderOut(nil);exit(0) }
        panel.appearance = NSAppearance(named:appearances[step])
        app.perform(.guardRow("listeners"))
        if step > 1 { app.perform(.review(.entry("two"))) }
        panel.surface.needsDisplay = true
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45) {
            guard foreground == NSWorkspace.shared.frontmostApplication?.processIdentifier else { exit(3) }
            let url = directory.appendingPathComponent("glass-\(step).png")
            precondition(!FileManager.default.fileExists(atPath:url.path))
            let process = Process()
            process.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
            process.arguments = ["-x","-o","-l",String(panel.windowNumber),url.path]
            try! process.run()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
            capture(step+1)
        }
    }
    capture(0)
}

// Exercise the same AppKit controls as the installed renderer with synthetic
// findings. The fake app has no watch, parent pipe or live defaults writes.
func testReview(_ app: App) {
    var state = guardFixture()
    let path = "/Applications/Example.app/Contents/MacOS/Server"
    let service = ServiceChecks.listeners("p51\0cServer\0\nf1\0n*:3000\0\nf2\0n*:3010\0",previous:[:],started:{ _ in 1 }) { _ in path }
    let changed = service.checks[0]
    let a = changed.entries[0], b = changed.entries[1]
    precondition(a.key != b.key && a.note.contains("Example") && !a.note.contains("/"))
    var start:UInt64 = 1
    let identity:(pid_t)->ActiveChecks.ProcessID? = { .init(pid:$0,started:start,name:"Server") }
    precondition(ServiceChecks.inspect(a,identify:identity,executable:{ _ in path },check:{ _ in .valid }).contains("passed"))
    precondition(ServiceChecks.inspect(a,identify:identity,executable:{ _ in "other" },check:{ _ in fatalError() }).contains("changed"))
    precondition(ServiceChecks.inspect(a,identify:identity,executable:{ _ in path },check:{ _ in start=2;return .valid }).contains("changed"))
    state.checks[10] = changed
    start = 1
    let key = Data(SHA256.hash(data:Data("0/com.example.demo.plist".utf8))).base64EncodedString()
    var job = GuardCheck("startup","Startup jobs",.review,"1 new","")
    job.entries = [GuardEntry(key:key,title:"Demo.plist",note:"New")]
    state.checks[8] = job
    ServiceChecks.linkJobs(&state.checks,listing:"51\t0\tinvalid/name",identify:identity,executable:{ _ in path })
    precondition(state.checks[10] == changed)
    ServiceChecks.linkJobs(&state.checks,listing:"51\t0\tcom.example.demo",identify:identity,executable:{ _ in path })
    precondition(state.checks[8].entries[0].relatedKey == a.key && state.checks[10].entries[0].relatedKey == key)
    let linked = state.checks[10].entries
    state.availableBaselines = ["listeners"]
    app.security = state
    app.show()
    let window = app.primary!, view = window.surface
    func checkLayout() {
        precondition(app.primary === window && !app.modal && NSApp.modalWindow == nil)
        for (i,button) in view.buttons.enumerated() {
            precondition(view.bounds.contains(button.frame))
            precondition(view.buttons.dropFirst(i+1).allSatisfy { !$0.frame.intersects(button.frame) })
        }
        view.updateLayer()
    }
    func hit(_ action:Action) {
        guard let control = view.buttons.first(where:{ $0.command == action }) else { fatalError("Missing review action \(action)") }
        control.performClick(nil)
        checkLayout()
    }
    hit(.page(.security))
    precondition(view.buttons[5].command == .guardRow("startup"))
    for row in state.rows {
        hit(.guardRow(row.id))
        precondition(view.reviewPage?.title == row.title && app.page == .security)
        hit(.back)
        precondition(view.reviewPage == nil && app.page == .security)
    }
    for action:Action in [.info,.guardHistory,.guardPrivacy,.guardInspect] {
        hit(action)
        precondition(view.reviewPage != nil)
        if action == .guardInspect {
            let app = URL(fileURLWithPath:"/Applications/Example.app")
            precondition(view.reviewPage?.allowsDrop == true && GuardReview.accepts([app]))
            precondition(!GuardReview.accepts([app,app]) && !GuardReview.accepts([app.deletingPathExtension()]))
            precondition(!GuardReview.accepts([URL(string:"https://invalid.example/a.app")!]))
        }
        hit(.back)
    }
    hit(.guardRow("listeners"))
    precondition(view.buttons.contains(where:{ $0.command == .review(.verify(linked[0])) }))
    hit(.review(.related("startup",key)))
    precondition(view.accessibilitySummary.contains("TCP 3000"))
    hit(.review(.related("listeners",a.key)))
    precondition(view.accessibilitySummary.contains("com.example.demo"))
    save(view,"review")
    hit(.review(.hold))
    precondition(app.holdReview)
    hit(.review(.entry(b.key)))
    precondition(view.accessibilitySummary.contains("3010") && !view.accessibilitySummary.contains("3000"))
    let decision = GuardDecision(id:changed.id,key:b.key,date:state.checkedAt!)
    hit(.review(.ask(decision)))
    save(view,"decision")
    precondition(view.buttons.contains(where:{ $0.command == .review(.confirm(decision)) }))
    hit(.back)
    precondition(app.review.confirmation == nil && app.review.focus == b.key)
    hit(.review(.ask(decision)))
    var busy = state
    busy.busy = true
    app.securityUpdate(busy)
    checkLayout()
    precondition(app.review.confirmation == nil && !view.buttons.contains(where:{ $0.command == .review(.confirm(decision)) }))
    state.checkedAt = Date()
    state.availableBaselines = []
    app.securityUpdate(state)
    app.perform(.review(.confirm(decision)))
    precondition(view.accessibilitySummary.contains("Nothing changed") && view.accessibilitySummary.contains("incomplete"))
    state.failed = true
    app.securityUpdate(state)
    precondition(view.accessibilitySummary.contains("out of date"))
    state.failed = false
    state.checks[10] = ServiceChecks.listeners("p51\0cServer\0\nf1\0n127.0.0.1:3000\0",previous:[:]) { _ in nil }.checks[0]
    state.checkedAt = Date()
    app.securityUpdate(state)
    precondition(view.accessibilitySummary.contains("no longer reports"))
    state.checks[10] = ServiceChecks.listeners(nil,previous:[:]) { _ in nil }.checks[0]
    state.checkedAt = Date()
    app.securityUpdate(state)
    precondition(view.accessibilitySummary.contains("retry the service list") && !view.accessibilitySummary.contains("this process"))
    precondition(!view.buttons.contains(where:{ if case .review(.ask) = $0.command { return true };return false }))
    hit(.back)
    precondition(!app.holdReview)
    hit(.guardRow("active"))
    hit(.guardInspect)
    hit(.back)
    precondition(app.review.screen == .finding("active"))
    hit(.back)
    state.checks[8] = GuardCheck("startup","Startup jobs",.pass,"400 unchanged",
        (1...400).map { "Job \($0)" }.joined(separator:"\n"))
    app.securityUpdate(state)
    hit(.guardRow("startup"))
    for i in 1..<50 { hit(.review(.browse(i))) }
    precondition(view.accessibilitySummary.contains("Job 400") && view.bounds.height < 700)
    hit(.back)
    hit(.guardInspect)
    app.review.waitingForApp = true
    state.inspecting = true
    state.busy = true
    app.securityUpdate(state)
    state.apply(GuardReport(checks:[GuardCheck("selection.signature","Selected app",.pass,"Signature intact","Example.app")]),selected:true)
    app.securityUpdate(state)
    precondition(view.accessibilitySummary.contains("Example.app") && !app.review.waitingForApp)
    state.selection = []
    app.securityUpdate(state)
    precondition(view.reviewPage == nil)
    hit(.back)
    app.dismiss()
    print("Passed all inline reviews, pin, app chooser, result, changed revision, partial checks, recheck, 400 items, back and hit targets")
}
