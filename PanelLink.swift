import AppKit
import Darwin

// Anonymous pipes only. No listener, files, shared defaults payload or persistent logs.
// Close the renderer when its parent exits, even if a modal panel was displayed.
enum PanelRequest: Codable {
    case guardJob(GuardIntent)
    case page(Page?), pause, setting(String), speed(Bool), folders([URL]), quit, closed
    #if VERIFY
    case proof(Page?, Double, Int, Int)
    #endif
}

enum PanelFrame: Codable {
    case start(NSRect, Bool, Bool)
    case security(GuardState), showSecurity, reviewRejected
    case update(PanelSample, PanelPreferences, Bool, Bool, Bool, String?, FolderSizes?)
    case dismiss
    #if VERIFY
    case visit(Page?), closeFromPanel
    #endif
}

struct PanelPreferences: Codable {
    let low: Int
    let quiet: Bool
}

// These readings are only used by the open panel. A private, serial reader
// enriches the matching sample before the UI sees it. No second timer and no
// process lists, volume names or Wi-Fi identities sent over the pipe.
final class PanelDetails {
    private let processes = ProcessRankingReader()
    private let storage = StorageReader()
    private let wireless = WirelessDetails()
    private var last: Snapshot?

    func prepare(_ frame: PanelFrame) -> PanelFrame {
        guard case .update(var update, let preferences, let paused, let scanning,
                           let testing, let result, let sizes) = frame else { return frame }
        var data = update.snapshot
        if let last, last.at == data.at {
            data.m = last.m
            data.d = last.d
            data.n = last.n
        } else if !paused {
            if last?.volumeRevision != data.volumeRevision {
                storage.invalidate()
                wireless.reset()
                processes.clearRanking()
            }
            processes.apply(data.ranking?.rawValue, to:&data.m)
            storage.applyDetails(data.detailPage?.rawValue ?? "overview", to:&data.d)
            if data.detailPage == .network { wireless.apply(to:&data.n) }
            else { wireless.reset() }
        }
        if paused { processes.clearRanking() }
        last = data
        update.snapshot = data
        return .update(update, preferences, paused, scanning, testing, result, sizes)
    }
}

// The pipe is ordered and private to one panel. Send the complete window on
// attach, reset or a skipped sample. Normal ticks carry just the newest point.
// A repeated frame (pause, job progress) can reuse the entire previous window.
struct PanelSample: Codable {
    var snapshot: Snapshot
    var keep: Int

    init(_ value: Snapshot, previous: Double?) {
        snapshot = value
        keep = 0
        let points = value.history
        if let previous, let last = points.last {
            if previous == last.time {
                keep = points.count
                snapshot.history = []
            } else if points.count > 1, points[points.count - 2].time == previous {
                keep = points.count - 1
                snapshot.history = [last]
            }
        }
    }

    func resolved(after previous: Snapshot) -> Snapshot {
        var result = snapshot
        if keep > 0 && keep <= previous.history.count {
            result.history = previous.history.suffix(keep) + snapshot.history
        }
        return result
    }
}

struct FolderSizes: Codable {
    var names: [String]
    var sizes: [UInt64]
    var incomplete: Bool
    var date: Date
    var files: Int

    init(_ value: Analysis) {
        names = value.categories.map(\.0)
        sizes = value.categories.map(\.1)
        incomplete = value.incomplete
        date = value.date
        files = value.files
    }
    var result: Analysis {
        Analysis(categories: Array(zip(names,sizes)), incomplete: incomplete, date: date, files: files)
    }
}

final class PanelLink<Outgoing: Encodable, Incoming: Decodable> {
    private let readEnd: FileHandle
    private let writeEnd: FileHandle
    private let writer = DispatchQueue(label: "monitor.frames", qos: .userInitiated)
    private let reader = DispatchQueue(label: "monitor.input", qos: .userInitiated)
    private var ended = false
    var lastSampleTime: Double?
    var receive: ((Incoming)->Void)?
    var closed: (()->Void)?

    init(read: FileHandle, write: FileHandle) {
        readEnd = read
        writeEnd = write
        // A click can close the other end while the next sample is being encoded.
        _ = fcntl(write.fileDescriptor, F_SETNOSIGPIPE, 1)
    }
    func listen(prepare: @escaping (Incoming)->Incoming = { $0 }) {
        reader.async { [weak self, readEnd] in
            var buffer = Data()
            let decoder = JSONDecoder()
            var block = [UInt8](repeating:0,count:16384)
            stream: while true {
                let count = Darwin.read(readEnd.fileDescriptor,&block,block.count)
                if count < 0 && errno == EINTR {continue}
                guard count > 0 else {break}
                buffer.append(contentsOf:block.prefix(count))
                if buffer.count > 4*1024*1024 { break }
                while let split = buffer.firstIndex(of: 10) {
                    guard let message = try? decoder.decode(Incoming.self, from: buffer[..<split]) else {break stream}
                    buffer.removeSubrange(...split)
                    let value = autoreleasepool { prepare(message) }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !self.ended else {return}
                        self.receive?(value)
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in self?.finish() }
        }
    }
    func send(_ value: Outgoing) {
        guard !ended else {return}
        writer.async { [weak self, writeEnd] in
            do {
                var d = try JSONEncoder().encode(value)
                d.append(10)
                try writeEnd.write(contentsOf:d)
            } catch {
                DispatchQueue.main.async { [weak self] in self?.finish() }
            }
        }
    }
    func finish() {
        guard !ended else {return}
        ended = true
        writer.async { [writeEnd] in try? writeEnd.close() }
        closed?()
    }
    func drain() {writer.sync {}}
}

typealias PanelInput = PanelLink<PanelRequest, PanelFrame>
typealias PanelOutput = PanelLink<PanelFrame, PanelRequest>

extension App {
    // The only persistent process owns the status item, history, alerts and jobs.
    // The short-lived copy owns AppKit's glass, icons and all drawing caches.
    func presentPanel(settings:Bool = false, pinned:Bool = false) {
        guard remote == nil, let executable = Bundle.main.executableURL else {return}
        let anchor = item?.button.flatMap { $0.window?.convertToScreen($0.convert($0.bounds,to:nil)) } ?? .zero
        let child = Process()
        let input = Pipe(), output = Pipe()
        child.executableURL = executable
        child.arguments = ["--dashboard"]
        #if VERIFY
        if checkingPanel { child.arguments = ["--dashboard", "--offscreen"] }
        #endif
        child.standardInput = input
        child.standardOutput = output
        let link = PanelOutput(read:output.fileHandleForReading,write:input.fileHandleForWriting)
        link.closed = { [weak self, weak link] in
            guard let self, let link, self.remote === link else {return}
            self.closePanel()
        }
        link.receive = { [weak self, weak link] request in
            guard let self, let link, self.remote === link else {return}
            switch request {
            case .guardJob(let job): self.securityIntent(job)
            case .closed: self.closePanel()
            case .quit: self.cancelJobs(); NSApp.terminate(nil)
            case .page(let p):
                self.page = p
                self.configure()
            case .setting(let key):
                if key == "location" {self.perform(.location)}
                else {self.applySetting(key)}
            case .pause: self.perform(.pause)
            case .speed(let start): self.runSpeedTest(start:start)
            case .folders(let roots): self.analyze(roots)
            #if VERIFY
            case .proof(let p, let age, let history, let count): self.checkFrame?(p,age,history,count)
            #endif
            }
        }
        do { try child.run() } catch {
            // A launch failure must leave a usable in-process panel.
            if settings {self.settings()} else {show()}
            return
        }
        renderer = child
        remote = link
        item?.button?.highlight(true)
        link.listen()
        link.send(.start(anchor,settings,pinned))
        link.send(.security(security))
        if paused || settings {sendFrame()}
        configure()
    }
    func closePanel() {
        guard let link = remote else {return}
        remote = nil
        page = nil
        renderer = nil
        item?.button?.highlight(false)
        link.send(.dismiss)
        link.finish()
        configure()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { [weak self] in
            guard self?.opened == false else {return}
            DispatchQueue.global(qos:.utility).async { _ = malloc_zone_pressure_relief(nil,0) }
        }
    }
    func sendFrame() {
        guard let remote else {return}
        let update = PanelSample(current, previous: remote.lastSampleTime)
        remote.lastSampleTime = current.history.last?.time
        remote.send(.update(update, PanelPreferences(low:low,quiet:quiet), paused, scanning, testing,
                            speedResult, analysis.map(FolderSizes.init)))
    }
    func runRenderer() {
        let link = PanelInput(read:.standardInput,write:.standardOutput)
        parentLink = link
        link.closed = { exit(0) }
        link.receive = { [weak self] message in self?.render(message) }
        link.listen(prepare:PanelDetails().prepare)
    }
    func render(_ frame:PanelFrame) {
        switch frame {
        case .start(let anchor, let menu, let pinned):
            menuAnchor = anchor
            menuOnly = menu
            pinnedOpen = pinned
        case .showSecurity: select(.security)
        case .security(let value): securityUpdate(value)
        case .reviewRejected: reviewRejected()
        case .dismiss: exit(0)
        case .update(let update, let preferences, let isPaused, let isScanning, let isTesting, let result, let sizes):
            let count = current.d.devices.count
            let data = update.resolved(after:current)
            panelPreferences = preferences
            current = data
            paused = isPaused
            scanning = isScanning
            testing = isTesting
            speedResult = result
            analysis = sizes?.result
            if menuOnly {
                menuOnly = false
                settings()
                dismiss()
                return
            }
            if primary == nil {show()}
            else {
                if page == .devices && count != current.d.devices.count {layout(reset:false)}
                refresh()
            }
            #if VERIFY
            if simulated, let surface = primary?.surface, data.ranking == page || ![Page.cpu,.memory,.battery].contains(page) {
                if let bitmap = surface.bitmapImageRepForCachingDisplay(in:surface.bounds) {
                    surface.cacheDisplay(in:surface.bounds,to:bitmap)
                }
                parentLink?.send(.proof(page,data.age,data.history.count,data.m.rows.count))
            }
            #endif
        #if VERIFY
        case .visit(let target):
            guard let view=primary?.surface else { fatalError("No live surface") }
            if page != nil {
                guard let back=view.buttons.first(where:{$0.command == .back}) else {fatalError("Missing back")}
                back.performClick(nil)
            }
            if let target {
                guard let button=view.buttons.first(where:{$0.command == .page(target)}) else {fatalError("Missing page")}
                button.performClick(nil)
            }
        case .closeFromPanel: dismiss()
        #endif
        }
    }
}
