import AppKit
import UserNotifications

// All ownership, timers, revisions and baseline commits live on the main queue.
// No installer, root helper, network server or recurring launchd job.
final class GuardWatch {
    typealias Observer = (GuardState) -> Void
    private let defaults: UserDefaults
    private let publish: Observer
    private(set) var state = GuardState()
    private var report: GuardReport?
    private var rollback: (before: GuardInventory, after: GuardInventory)?
    private var active = false, pending = false
    private var worker: Process?
    private var timer: Timer?
    private var next: DispatchWorkItem?
    private var lastStart: Double = -100
    private var folders = [NSHomeDirectory()+"/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]
    private var cooldown: Double = 60
    #if VERIFY
    func observeFixture(_ folder:URL) {
        precondition(!active)
        folders = [folder.path]
        cooldown = 0
    }
    #endif
    private var watches: [DispatchSourceFileSystemObject] = []
    private var launchObserver: NSObjectProtocol?
    private var recentWarnings = [String: String]()
    private static let prefix = "guard.v1."

    init(defaults: UserDefaults, publish: @escaping Observer) {
        self.defaults = defaults
        self.publish = publish
    }

    func setActive(_ enabled: Bool) {
        guard enabled != active else { return }
        active = enabled
        if !enabled {
            timer?.invalidate()
            timer = nil
            next?.cancel()
            next = nil
            pending = false
            if let launchObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(launchObserver)
                self.launchObserver = nil
            }
            watches.forEach { $0.cancel() }
            watches.removeAll()
            cancel()
            return
        }
        let timer = Timer(timeInterval: 900, repeats: true) { [weak self] _ in self?.event() }
        timer.tolerance = 25
        RunLoop.main.add(timer, forMode:.common)
        self.timer = timer
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object:nil, queue:.main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular else { return }
            self?.event()
        }
        watchFolders()
        lastStart = -100
        event()
    }

    private func watchFolders() {
        watches.forEach { $0.cancel() }
        watches.removeAll()
        for path in folders {
            let fd = open(path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_DIRECTORY)
            #if VERIFY
            if cooldown == 0 { precondition(fd >= 0,"Fixture folder was not watched") }
            #endif
            guard fd >= 0 else { continue }
            let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                eventMask: [.write,.delete,.rename,.attrib,.revoke], queue:.main)
            watch.setCancelHandler { close(fd) }
            watch.setEventHandler { [weak self] in self?.event() }
            watch.resume()
            watches.append(watch)
        }
    }

    // Coalesce launch/install bursts and retain a final trailing check. The
    // regular sweep also catches edits that don't change a directory entry.
    func event() {
        guard active, next == nil else { return }
        if worker != nil { pending = true; return }
        let task = DispatchWorkItem { [weak self] in
            self?.next = nil
            self?.check()
        }
        next = task
        let wait = max(2, lastStart + cooldown - ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.asyncAfter(deadline:.now()+wait, execute:task)
    }

    func cancel() {
        guard let task = worker else { return }
        worker = nil
        if task.isRunning { task.terminate() }
        state.busy = false
        state.inspecting = false
        publish(state)
        flush()
    }

    private func flush() {
        guard pending else { return }
        pending = false
        event()
    }

    func check(_ url: URL? = nil) {
        guard active, worker == nil, let path = Bundle.main.executableURL else { return }
        let selected = url != nil
        if !selected {
            lastStart = ProcessInfo.processInfo.systemUptime
            next?.cancel()
            next = nil
            watchFolders()
        }
        let request = GuardRequest(startup:old("startup"), listeners:old("listeners"), application:url)
        let task = Process(), input = Pipe(), output = Pipe()
        task.executableURL = path
        task.arguments = ["--security-worker"]
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        task.qualityOfService = .utility
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        state.busy = true
        state.inspecting = selected
        publish(state)
        worker = task
        do { try task.run() } catch { finished(task, nil, selected); return }

        DispatchQueue.main.asyncAfter(deadline:.now()+(selected ? 90 : 20)) { [weak self, weak task] in
            guard let self, let task, self.worker === task else { return }
            if task.isRunning { task.terminate() }
            self.finished(task, nil, selected)
        }
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let result: GuardReport? = autoreleasepool {
                do {
                    let data = try JSONEncoder().encode(request)
                    try input.fileHandleForWriting.write(contentsOf:data)
                    try input.fileHandleForWriting.close()
                    let bytes = try output.fileHandleForReading.readToEnd()
                    task.waitUntilExit()
                    guard task.terminationStatus == 0, let bytes else { return nil }
                    return try JSONDecoder().decode(GuardReport.self,from:bytes)
                } catch {
                    try? input.fileHandleForWriting.close()
                    return nil
                }
            }
            DispatchQueue.main.async { [weak self] in self?.finished(task, result, selected) }
        }
    }

    private func finished(_ task: Process, _ result: GuardReport?, _ selected: Bool) {
        guard worker === task else { return }
        worker = nil
        state.apply(result, selected:selected)
        if !selected {
            report = result
            if let result {
                for (id, snapshot) in [("startup",result.startup), ("listeners",result.listeners)] {
                    if let snapshot, old(id) == nil { defaults.set(snapshot, forKey: Self.prefix + id) }
                }
            }
        }
        publish(state)
        notify()
        flush()
    }

    func clearSelection() {
        guard !state.busy else { return }
        state.selection = []
        state.selectedAt = nil
        publish(state)
        notify()
    }

    private func old(_ id: String) -> GuardInventory? {
        defaults.dictionary(forKey: Self.prefix + id) as? GuardInventory
    }

    // Resolve the opaque key using the worker's snapshot. The renderer never
    // supplies a replacement fingerprint or a whole list to approve.
    func accept(_ choice: GuardDecision) -> Bool {
        let id = choice.id
        guard active, !state.busy, !state.stale, state.checkedAt == choice.date,
              ["startup","listeners"].contains(id), state.availableBaselines.contains(id),
              let row = state.checks.first(where:{ $0.id == id && $0.level == .review }),
              let entry = row.entries.first(where:{ $0.key == choice.key }),
              let before = old(id),
              let snapshot = id == "startup" ? report?.startup : report?.listeners else { return false }
        var after = before
        if id == "startup", choice.key == "removed" {
            after = before.filter { snapshot[$0.key] != nil }
        } else {
            guard let fingerprint = snapshot[choice.key] else { return false }
            after[choice.key] = fingerprint
        }
        guard after != before else { return false }
        defaults.set(after, forKey:Self.prefix + id)
        rollback = (before,after)
        state.receipt = GuardReceipt(token:UUID(),id:id,title:entry.title)
        check()
        return true
    }

    func undo(_ token: UUID) -> Bool {
        guard active, !state.busy, let receipt = state.receipt, receipt.token == token,
              let rollback, old(receipt.id) == rollback.after else { return false }
        defaults.set(rollback.before, forKey:Self.prefix + receipt.id)
        self.rollback = nil
        state.receipt = nil
        check()
        return true
    }

    private func notify() {
        var current = [String:String]()
        var changed = [String]()
        for row in state.rows where row.level.needsReview {
            let key = row.level.rawValue + row.value + row.detail
            current[row.id] = key
            if recentWarnings[row.id] != key { changed.append(row.title) }
        }
        if state.failed { current["worker"] = "failed" }
        if state.failed && recentWarnings["worker"] == nil { changed.append("Check interrupted") }
        recentWarnings = current
        guard !changed.isEmpty, defaults.bool(forKey:"notify.security") else { return }
        let body = UNMutableNotificationContent()
        body.title = "Security review"
        body.body = changed.prefix(3).joined(separator:" · ") + ". Open Mac Monitor to review."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:"warning.security",content:body,trigger:nil))
    }
}
