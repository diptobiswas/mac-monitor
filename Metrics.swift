import Foundation
import Darwin

struct Metrics: Codable {
    var user: Double?
    var system: Double?
    var uptime: Double = 0
    var total: UInt64 = 0
    var active: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var swap: UInt64 = 0
    var swapRate: Double?
    var pressure = "Unknown"
    var chip = ""
    var rows: [Consumer] = []
    var readable = 0
    var scanned = 0
    var energyInterval: Double = 0
    var hasVM = false
    var hasSwap = false
}

struct Consumer: Codable {
    var name: String
    var appPath: String?
    var value: Double
    var breakdown: [String]
}

struct HostTicks {
    let user, system, idle, nice: UInt32

    func load(since old: Self) -> (Double, Double)? {
        // These are four independent wrapping natural_t counters.
        let u = Double(user &- old.user) + Double(nice &- old.nice)
        let s = Double(system &- old.system)
        let total = u + s + Double(idle &- old.idle)
        guard total > 0 else { return nil }
        return (100 * u / total, 100 * s / total)
    }

    static func read(_ host: host_t) -> Self? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return Self(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }
}

private func sysValue<T>(_ key: String, _ value: inout T) -> Bool {
    var size = MemoryLayout<T>.size
    return withUnsafeMutableBytes(of: &value) {
        sysctlbyname(key, $0.baseAddress, &size, nil, 0) == 0 && size == $0.count
    }
}

private final class PressureMonitor {
    private let source = DispatchSource.makeMemoryPressureSource(
        eventMask: [.normal, .warning, .critical], queue: .global(qos: .utility))
    private let lock = NSLock()
    private var label = "Unknown"

    init() {
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.label = Self.name(self.source.data) }
        }
        source.resume()
    }

    static func name(_ event: DispatchSource.MemoryPressureEvent) -> String {
        switch event {
        case .normal: return "Normal"
        case .warning: return "Warning"
        case .critical: return "Critical"
        default: return "Unknown"
        }
    }

    func read() -> String {
        // An event need not arrive at startup. The sysctl is optional across OS releases.
        var raw: Int32 = 0
        if sysValue("kern.memorystatus_vm_pressure_level", &raw), raw > 0 {
            return Self.name(.init(rawValue: UInt(raw)))
        }
        return lock.withLock { label }
    }

    deinit { source.cancel() }
}

struct ProcessIdentity: Hashable {
    let pid: pid_t
    let start: UInt64
    let executable: UUID
}

struct ProcessLabel {
    let executable: String
    var appPath: String?

    // A shared Python.app can host unrelated services. Keep one row per PID.
    // A product-specific Application Support directory is a context clue. Never
    // expose arbitrary working directories, command lines, or environment values.
    static func supportName(_ cwd: String, projectFolder: String? = Bundle.main.object(
        forInfoDictionaryKey: "MMProjectFolder") as? String) -> String? {
        guard let boundary = cwd.range(of: "/Library/Application Support/") else {return nil}
        let parts = cwd[boundary.upperBound...].split(separator:"/", maxSplits: 2)
        let nested = projectFolder.map { parts.first == Substring($0) } ?? false
        guard let part = parts.dropFirst(nested ? 1 : 0).first, !part.hasPrefix("."), part.count <= 48,
              !part.contains(where: { $0.isNewline || $0 == "\t" }) else {return nil}
        return String(part)
    }

    init(path: String, pid: pid_t, workingDirectory: String? = nil) {
        let leaf = path.isEmpty ? "PID \(pid)" : path.lastIndex(of: "/").map {
            String(path[path.index(after: $0)...])
        } ?? path
        var bundle: String?
        if let suffix = path.range(of: ".app/Contents/", options: .literal) {
            bundle = String(path[..<suffix.lowerBound]) + ".app"
        }
        if leaf.lowercased() == "python" && (bundle == nil || bundle?.hasSuffix("/Python.app") == true) {
            if let parent = path.range(of:"/tools/"), path.hasSuffix("/bin/python"),
               let tool = path[parent.upperBound...].split(separator:"/", maxSplits: 1).first {
                executable = "\(tool) · Python"
                return
            }
            var directory = workingDirectory
            if directory == nil {
                var buffer = [CChar](repeating:0,count:Int(MAXPATHLEN))
                if MMWorkingDirectory(pid,&buffer,UInt32(buffer.count)) {directory = String(cString:buffer)}
            }
            if let context = directory.flatMap({ Self.supportName($0) }) {
                executable = "\(context) · Python"
            } else {
                executable = "Python · PID \(pid)"
            }
            return
        }
        executable = leaf
        appPath = bundle
    }
}

struct ProcessSample {
    let identity: ProcessIdentity
    let cpu, energy, memory: UInt64
    let sampledAt: UInt64
    let label: ProcessLabel

    func share(since old: Self, cores: Int) -> Double? {
        guard old.identity == identity, cpu >= old.cpu, sampledAt > old.sampledAt, cores > 0 else { return nil }
        let ticks = sampledAt - old.sampledAt
        // ri_user_time and ri_system_time use the same timebase as mach_absolute_time.
        return Double(cpu - old.cpu) / Double(ticks) * 100 / Double(cores)
    }
}

struct EnergyWindow {
    private struct Interval {
        var seconds: Double
        var joules: [ProcessIdentity: Double]
    }
    private var intervals: [Interval] = []
    private(set) var seconds: Double = 0

    mutating func append(_ joules: [ProcessIdentity: Double], duration: Double) {
        guard duration > 0, duration <= 10 else {
            self = Self()
            return
        }
        intervals.append(Interval(seconds: duration, joules: joules))
        seconds += duration
        while intervals.count > 16 || seconds - intervals[0].seconds >= 10 {
            seconds -= intervals.removeFirst().seconds
        }
        // Weight the oldest interval by its overlap with the last ten seconds.
        if seconds > 10 {
            let factor = 1 - (seconds - 10) / intervals[0].seconds
            intervals[0].joules = intervals[0].joules.mapValues { $0 * factor }
            intervals[0].seconds *= factor
            seconds = 10
        }
    }

    func watts(_ key: ProcessIdentity) -> Double? {
        guard seconds > 0 else { return nil }
        var total = 0.0
        for interval in intervals {
            total += interval.joules[key] ?? 0
        }
        return total / seconds
    }
}

private enum Owner: Hashable {
    case app(String)
    case individual(pid_t)
}

struct ConsumerRanking {
    private typealias Member = (pid: pid_t, name: String, value: Double)
    private struct Group {
        let first: Member
        var others: [Member] = []
        var total = 0.0

        mutating func add(_ member: Member) {
            if total > 0 { others.append(member) }
            total += member.value
        }

        func outranks(_ other: Group) -> Bool {
            total == other.total ? first.pid < other.first.pid : total > other.total
        }
    }
    private var groups: [Owner: Group] = [:]

    mutating func insert(_ process: ProcessSample, value: Double) {
        guard value > 0, value.isFinite else { return }
        let pid = process.identity.pid
        let owner = process.label.appPath.map(Owner.app) ?? .individual(pid)
        let member = (pid, process.label.executable, value)
        groups[owner, default: Group(first: member)].add(member)
    }

    func rows(_ rank: String) -> [Consumer] {
        func format(_ value: Double) -> String {
            switch rank {
            case "memory": return String(format: "%.1f MiB", value / 1_048_576)
            case "battery": return String(format: "%.1f mW", value * 1_000)
            default: return String(format: "%.2f%%", value)
            }
        }
        // Rank only after adding every helper. Most owners are single processes,
        // so they need neither a member array allocation nor a full list sort.
        var leaders: [(Owner, Group)] = []
        leaders.reserveCapacity(5)
        for (owner, group) in groups {
            if leaders.count == 5 {
                guard group.outranks(leaders[4].1) else { continue }
                leaders.removeLast()
            }
            let slot = leaders.firstIndex { group.outranks($0.1) } ?? leaders.count
            leaders.insert((owner, group), at: slot)
        }
        return leaders.map { owner, group in
            let entries = [group.first] + group.others
            var path: String?
            var name = group.first.name
            if case let .app(bundle) = owner {
                path = bundle
                name = String(bundle.split(separator: "/").last?.dropLast(4) ?? "")
            }
            let details = entries.sorted { $0.2 > $1.2 }.map { pid, executable, value in
                let label = executable == "Python · PID \(pid)" ? executable : "\(executable) · \(pid)"
                return "\(label) · \(format(value))"
            }
            return Consumer(name: name, appPath: path, value: group.total, breakdown: details)
        }
    }
}

// Owned by the serial sampling queue. No timers, file scans or UI work.
final class MetricsReader {
    private let host = mach_host_self()
    private let pressure = PressureMonitor()
    private let page = UInt64(getpagesize())
    private let chip: String = {
        var bytes = [CChar](repeating: 0, count: 256)
        var size = bytes.count
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return "CPU" }
        return String(cString: bytes)
    }()
    private let secondsPerTick: Double = {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return Double(scale.numer) / Double(scale.denom) / 1e9
    }()
    private var lastHost: HostTicks?
    private var lastSwap: UInt64?
    private var lastTime: UInt64 = 0
    private var lastCores = 0
    private let ranking = ProcessRankingReader()

    deinit { mach_port_deallocate(mach_task_self_, host) }

    func reset() {
        lastTime = 0
        lastHost = nil
        lastSwap = nil
        clearRanking()
    }

    func clearRanking() { ranking.clearRanking() }

    func read(rank: String?) -> Metrics {
        let now = mach_absolute_time()
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let ticks = now &- lastTime
        let elapsed = Double(ticks) * secondsPerTick
        if lastTime == 0 || cores != lastCores || elapsed > 10 { reset() }
        lastTime = now
        lastCores = cores

        var result = Metrics()
        result.chip = chip
        result.total = ProcessInfo.processInfo.physicalMemory
        result.pressure = pressure.read()
        var boot = timeval()
        if sysValue("kern.boottime", &boot) {
            result.uptime = max(0, Date().timeIntervalSince1970 - Double(boot.tv_sec) - Double(boot.tv_usec) / 1e6)
        }
        let cpu = HostTicks.read(host)
        if let lastHost, let (user, system) = cpu?.load(since: lastHost) {
            result.user = user
            result.system = system
        }
        lastHost = cpu

        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if status == KERN_SUCCESS {
            result.hasVM = true
            result.active = UInt64(vm.active_count) * page
            result.wired = UInt64(vm.wire_count) * page
            result.compressed = UInt64(vm.compressor_page_count) * page
            if let lastSwap, vm.swapouts >= lastSwap, elapsed > 0 {
                result.swapRate = Double(vm.swapouts - lastSwap) * Double(page) / elapsed
            }
            lastSwap = vm.swapouts
        } else {
            lastSwap = nil
        }
        var swap = xsw_usage()
        result.hasSwap = sysValue("vm.swapusage", &swap)
        if result.hasSwap { result.swap = swap.xsu_used }

        ranking.apply(rank, to:&result)
        return result
    }
}

// A panel can collect its own process list. The status item never needs
// executable names, helper paths or per-process counters for its alerts.
final class ProcessRankingReader {
    private var previous: TimeInterval?
    private var lastCores = 0
    private var processes: [pid_t: ProcessSample] = [:]
    private var window = EnergyWindow()
    private var lastRank: String?
    private lazy var pids = [pid_t](repeating: 0, count: 2048)

    func clearRanking() {
        processes = [:]
        window = EnergyWindow()
        lastRank = nil
        previous = nil
    }

    func apply(_ rank:String?, to result:inout Metrics) {
        guard let rank, rank == "memory" || rank == "cpu" || rank == "battery" else {
            if lastRank != nil { clearRanking() }
            return
        }
        let now=ProcessInfo.processInfo.systemUptime
        let cores=ProcessInfo.processInfo.activeProcessorCount
        let elapsed=now-(previous ?? now)
        if cores != lastCores || elapsed > 10 || elapsed <= 0 { clearRanking() }
        previous=now
        lastCores=cores
        scan(rank,elapsed:elapsed,cores:cores,result:&result)
    }

    private func scan(_ rank: String, elapsed: Double, cores: Int, result: inout Metrics) {
        var count = 0
        repeat {
            let size = Int32(pids.count * MemoryLayout<pid_t>.stride)
            count = Int(proc_listallpids(&pids, size))
            guard count > 0 else { clearRanking(); return }
            if count < pids.count { break }
            pids = [pid_t](repeating: 0, count: pids.count * 2)
        } while true

        var current: [pid_t: ProcessSample] = [:]
        current.reserveCapacity(count)
        var ranking = ConsumerRanking()
        var energy: [ProcessIdentity: Double] = [:]
        var path = [CChar](repeating: 0, count: 4096)
        var usage = rusage_info_v6()
        for pid in pids.prefix(count) where pid > 0 {
            result.scanned += 1
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
                }
            }
            guard status == 0 else { continue }
            let sampledAt = mach_absolute_time()
            result.readable += 1
            let key = ProcessIdentity(pid: pid, start: usage.ri_proc_start_abstime,
                                      executable: UUID(uuid: usage.ri_uuid))
            let old = processes[pid]
            let label: ProcessLabel
            if let old, old.identity == key {
                label = old.label
            } else {
                let length = proc_pidpath(pid, &path, UInt32(path.count))
                label = ProcessLabel(path: length > 0 ? String(cString: path) : "", pid: pid)
            }
            let sample = ProcessSample(identity: key, cpu: usage.ri_user_time &+ usage.ri_system_time,
                                       energy: usage.ri_energy_nj, memory: usage.ri_phys_footprint,
                                       sampledAt: sampledAt, label: label)
            current[pid] = sample
            if rank == "memory" {
                ranking.insert(sample, value: Double(sample.memory))
            } else if let old, old.identity == key {
                if rank == "cpu", let share = sample.share(since: old, cores: cores) {
                    ranking.insert(sample, value: share)
                } else if rank == "battery", sample.energy > old.energy {
                    energy[key] = Double(sample.energy - old.energy) / 1e9
                }
            }
        }
        if rank == "battery", lastRank == "battery" {
            window.append(energy, duration: elapsed)
            result.energyInterval = window.seconds
            for sample in current.values {
                if let watts = window.watts(sample.identity) {
                    ranking.insert(sample, value: watts)
                }
            }
        } else {
            window = EnergyWindow()
        }
        result.rows = ranking.rows(rank)
        processes = current
        lastRank = rank
    }
}
