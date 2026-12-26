import Foundation

typealias GuardInventory = [String:String]

struct GuardRequest: Codable {
    var startup: GuardInventory?
    var listeners: GuardInventory?
    var application: URL?
}

struct GuardReport: Codable {
    var checks: [GuardCheck]
    var startup: GuardInventory?
    var listeners: GuardInventory?

    static func perform(_ request: GuardRequest) -> Self {
        if let url = request.application {
            guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return Self(checks: []) }
            let clean = url.lastPathComponent.unicodeScalars.filter {
                CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0)
            }
            let name = String(String.UnicodeScalarView(clean.prefix(64)))
            return Self(checks: MalwareChecks.assess(url).map {
                GuardCheck($0.id, $0.title, $0.level, $0.value, name + " · " + $0.detail, $0.action)
            })
        }
        let deadline = DispatchTime.now() + 2
        let radio = WirelessRead { ServiceChecks.readWiFi() }
        let jobs = StartupChecks.run(previous:request.startup)
        let services = ServiceChecks.run(previous:request.listeners)
        var checks = ProtectionChecks.run()
        checks += MalwareChecks.run()
        checks += ActiveChecks.run()
        checks += jobs.checks
        checks += services.checks
        if checks.contains(where:{ ($0.id == "listeners" || $0.id == "startup") && $0.level == .review }),
           let listing = GuardCommand.run("/bin/launchctl",["list"],timeout:0.5) {
            ServiceChecks.linkJobs(&checks,listing:listing)
        }
        checks.append(ServiceChecks.wifiResult(radio,until:deadline))
        checks.append(GuardProxy.run())
        return Self(checks:checks, startup:jobs.inventory, listeners:services.inventory)
    }

    // Runs before AppKit starts. Read a single bounded request over an anonymous pipe.
    static func worker() -> Never {
        let input = FileHandle.standardInput
        var bytes = Data()
        while let chunk = try? input.read(upToCount: 16384), !chunk.isEmpty {
            bytes.append(chunk)
            if bytes.count > 1_048_576 { exit(1) }
        }
        guard let request = try? JSONDecoder().decode(GuardRequest.self, from:bytes),
              let out = try? JSONEncoder().encode(perform(request)), out.count <= 1_048_576 else { exit(1) }
        FileHandle.standardOutput.write(out)
        exit(0)
    }
}

extension GuardLevel {
    var needsReview: Bool { self == .review || self == .alert }
    var caption: String {
        switch self {
        case .pass: return "Passed"
        case .info: return "Information"
        case .unknown: return "Unverified"
        case .review: return "Review"
        case .alert: return "Alert"
        }
    }
}

struct GuardMoment: Codable, Equatable {
    let date: Date
    let level: GuardLevel
    let summary: String
}

// Only the two inventories ever go to UserDefaults. Reports, change details,
// selected app and activity stay in memory for the duration of this session.
struct GuardState: Codable, Equatable {
    var checks: [GuardCheck] = []
    var selection: [GuardCheck] = []
    var moments: [GuardMoment] = []
    var checkedAt: Date?
    var selectedAt: Date?
    var availableBaselines: [String] = []
    var receipt: GuardReceipt?
    var ordered: [GuardCheck] {
        let list = rows
        return list.filter { $0.level == .alert } + list.filter { $0.level == .review } +
            list.filter { !$0.level.needsReview }
    }
    var busy = false
    var inspecting = false
    var failed = false
    var rows: [GuardCheck] { selection + checks }
    var reviews: Int { rows.filter { $0.level.needsReview }.count }
    var gaps: Int { rows.filter { $0.level == .unknown }.count }
    var stale: Bool {
        guard let date = checkedAt else { return true }
        return failed || date.timeIntervalSinceNow < -1080 || date.timeIntervalSinceNow > 60
    }
    var level: GuardLevel {
        if rows.contains(where: { $0.level == .alert }) { return .alert }
        if reviews > 0 { return .review }
        if stale || gaps > 0 || checks.isEmpty { return .unknown }
        return .pass
    }
    var headline: String {
        if level == .alert { return "Security alert" }
        if reviews > 0 { return "\(reviews) to review" }
        if failed { return "Check interrupted" }
        if checkedAt == nil { return busy ? "Checking this Mac" : "Waiting to check" }
        if stale { return "Check overdue" }
        if gaps > 0 { return "Partial coverage" }
        return "No warnings"
    }
    var badge: String {
        if level == .alert { return "Alert" }
        if reviews > 0 { return "Review \(reviews)" }
        if busy { return "Checking" }
        if failed { return "Retry" }
        if checkedAt != nil && stale { return "Overdue" }
        if gaps > 0 { return "Partial" }
        return "Security"
    }
    var summary: String { "\(rows.count) checks · \(gaps) unverified" }
    var message: String {
        if busy { return inspecting ? "Inspecting app…" : "Checking now…" }
        let stamp = checkedAt.map { $0.formatted(date:Calendar.current.isDateInToday($0) ? .omitted : .abbreviated, time:.shortened) }
        if failed { return stamp.map { "Failed · last success " + $0 } ?? "Couldn’t complete check" }
        return stamp.map { "Last checked " + $0 } ?? "Automatic checks every 15 min"
    }
    mutating func apply(_ report: GuardReport?, selected: Bool, now:Date = Date()) {
        busy = false
        inspecting = false
        if selected {
            if let report, !report.checks.isEmpty {
                selection = report.checks
            } else {
                selection = [GuardCheck("selection.failure","Selected app",.unknown,"Incomplete","The assessment failed or timed out. Choose a local app and try again.")]
            }
            selectedAt = now
        } else {
            failed = report?.checks.isEmpty != false
            if let report, !failed {
                checks = report.checks
                checkedAt = now
                availableBaselines = []
                if report.startup != nil { availableBaselines.append("startup") }
                if report.listeners != nil { availableBaselines.append("listeners") }
            }
        }
        let sampled = report?.checks ?? []
        let concerns = sampled.filter { $0.level.needsReview }.map(\.title)
        let mark:GuardLevel = sampled.contains(where:{$0.level == .alert}) ? .alert :
            !concerns.isEmpty ? .review : sampled.isEmpty || sampled.contains(where:{$0.level == .unknown}) ? .unknown : .pass
        let text = sampled.isEmpty ? "Check interrupted" :
            !concerns.isEmpty ? concerns.joined(separator:", ") :
            mark == .unknown ? "Partial coverage" : "No warnings"
        moments.append(GuardMoment(date:now, level:mark, summary:(selected ? "App · " : "Mac · ") + text))
        if moments.count > 12 { moments.removeFirst() }
    }
}
