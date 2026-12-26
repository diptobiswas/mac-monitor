import AppKit
import IOKit.ps

enum Page: String, CaseIterable, Codable {
    case disk, memory, battery, cpu, network, devices, security
    var title: String {
        switch self {
        case .disk: return "Storage"
        case .cpu: return "CPU"
        default: return rawValue.capitalized
        }
    }
    var symbol: String {
        switch self {
        case .disk: return "internaldrive.fill"
        case .memory: return "memorychip.fill"
        case .battery: return "battery.75percent"
        case .cpu: return "cpu"
        case .network: return "wifi"
        case .devices: return "externaldrive.fill"
        case .security: return "shield.lefthalf.filled"
        }
    }
}

struct PointSample: Codable {
    let time: Double
    let user, system, down, up: Double?
    let route: Date
}
struct Snapshot: Codable {
    var m = Metrics()
    var h = Hardware()
    var d = Storage()
    var n = Traffic()
    var history = [PointSample]()
    var at = Date.distantPast
    var busy = 0
    var ranking: Page?
    var detailPage: Page?
    var volumeRevision = 0
    var load: Double? {
        guard let u = m.user, let s = m.system else { return nil }
        return min(100, u+s)
    }
    var age: Double { max(0, -at.timeIntervalSinceNow) }
    func status(lowSpace: Int) -> Signal {
        if at == .distantPast { return Signal("Reading your Mac", "Waiting for the first sample", nil) }
        if h.thermal.lowercased() == "critical" || h.thermal.lowercased() == "serious" {
            return Signal("Thermal pressure", "macOS reports \(h.thermal.lowercased()) thermal load", .cpu, true)
        }
        if m.pressure == "Critical" { return Signal("Critical memory pressure", "Review high-memory apps", .memory, true) }
        if let warning = h.warning, warning > 0 { return Signal("SSD warning", "SMART reported a drive warning", .disk, true) }
        if m.pressure == "Warning" { return Signal("Memory pressure", "macOS reports elevated pressure", .memory, true) }
        if let total = d.total, let free = d.free, total > 0, Double(free)/Double(total) < Double(lowSpace)/100 {
            return Signal("Storage running low", "Below your \(lowSpace)% free space threshold", .disk, true)
        }
        if let charge = h.charge, charge <= 10 && h.source.lowercased().contains("battery") {
            return Signal("Battery running low", "Connect a power adapter", .battery, true)
        }
        if busy >= 20 { return Signal("CPU busy", "Over 90% load for \(busy) seconds", .cpu) }
        if !m.hasVM || m.pressure == "Unknown" || d.free == nil || h.thermal == "Unknown" {
            return Signal("Limited readings", "Some system metrics are unavailable", nil)
        }
        return Signal("Running smoothly", "No current warnings", nil)
    }
}
struct Signal {
    let title: String
    let note: String
    let page: Page?
    let warning: Bool
    init(_ title:String, _ note:String, _ page:Page?, _ warning:Bool = false) {
        self.title=title; self.note=note; self.page=page; self.warning=warning
    }
}

// All counter state and the one timer belong to this serial queue. UI sees values only.
final class Monitor {
    let queue = DispatchQueue(label:"monitor.read", qos:.utility)
    private lazy var metrics = MetricsReader()
    private lazy var storage = StorageReader()
    private lazy var hardware = HardwareReader()
    var pathChanged: (() -> Void)?
    private lazy var network = NetworkReader { [weak self] in
        DispatchQueue.main.async { [weak self] in self?.pathChanged?() }
    }
    private var timer: DispatchSourceTimer?
    private var busyStart: Double?
    private var sample = Snapshot()
    private var visible = false, stopped = true, quiet = false
    private var separatePanel = false
    private var page: Page?
    private var lastEvent = -100.0
    private var version = 0
    var update: ((Snapshot)->Void)?
    private var wanted = 0
    func configure(open:Bool, page:Page?, paused:Bool, quiet:Bool, separatePanel:Bool) {
        wanted += 1
        let id = wanted
        queue.async { [self] in
            self.version = id
            self.timer?.cancel(); self.timer = nil
            let reset = self.stopped || paused || (self.quiet && !self.visible)
            if open && !self.visible { self.storage.invalidate() }
            self.stopped = paused
            self.visible = open
            self.separatePanel = separatePanel
            self.page = open ? page : nil
            self.quiet = quiet
            if reset {
                self.sample.volumeRevision &+= 1
                self.metrics.reset(); self.network.reset()
                self.storage.invalidate(); self.hardware.invalidate()
                self.sample.history.removeAll(keepingCapacity:true)
                self.busyStart = nil
            }
            if !open || paused { self.hardware.closeSensors() }
            guard !paused else { return }
            if !open { self.metrics.clearRanking() }
            if !open && quiet { self.sample.m.rows = []; return }
            let source = DispatchSource.makeTimerSource(queue:self.queue)
            source.setEventHandler { [weak self] in self?.tick() }
            source.schedule(deadline: .now() + (open ? (reset ? 0.3 : 1) : 5),
                            repeating: open ? 1 : 5, leeway: .milliseconds(open ? 40 : 700))
            self.timer = source
            source.resume()
            if open || reset { self.tick() }
            else { self.sample.m.rows = [] }
        }
    }
    func event(storage:Bool = false) {
        queue.async { [self] in
            if storage {
                self.storage.invalidate()
                self.sample.volumeRevision &+= 1
            } else { self.hardware.invalidatePower() }
            let now = ProcessInfo.processInfo.systemUptime
            guard !self.stopped, now - self.lastEvent > 0.25 else { return }
            self.lastEvent = now
            self.tick()
        }
    }
    private func tick() {
        autoreleasepool {
            let detail = visible ? page?.rawValue ?? "overview" : nil
            let now = ProcessInfo.processInfo.systemUptime
            let rank = page == .battery || page == .cpu || page == .memory ? page : nil
            sample.m = metrics.read(rank:separatePanel ? nil : rank?.rawValue)
            sample.detailPage = page
            sample.ranking = rank
            sample.h = hardware.read(detail:detail)
            sample.d = storage.read(detail:detail, includeDevices:!separatePanel)
            sample.n = network.read(detail:!separatePanel && page == .network)
            sample.at = Date()
            if (sample.load ?? 0) > 90 {
                if busyStart == nil { busyStart = now }
            } else { busyStart = nil }
            sample.busy = Int(max(0,now - (busyStart ?? now)))
            let p = PointSample(time:now,user:sample.m.user,system:sample.m.system,
                                down:sample.n.down,up:sample.n.up,route:sample.n.since)
            if let last = sample.history.last, now-last.time < 0.15 { sample.history.removeLast() }
            sample.history.append(p)
            sample.history.removeAll { now-$0.time > 60 }
            let id = version, value = sample
            DispatchQueue.main.async { [weak self] in
                guard let self, self.wanted == id else { return }
                self.update?(value)
            }
        }
    }
}
