import Foundation
import Darwin

enum GuardLevel: String, Codable { case pass, info, unknown, review, alert }
enum GuardAction: String, Codable { case none, privacy, fileVault, firewall, updates, sharing, loginItems, network, applications }

// Keys never come from a label. The resident sampler resolves them against
// the exact completed scan before changing a comparison.
struct GuardEntry: Codable, Equatable {
    let key: String
    let title: String
    var note: String
    var process: ServiceProcess?
    var relatedKey: String?
}

struct ServiceProcess: Codable, Equatable {
    let pid: pid_t
    let started: UInt64
    let port: UInt16
}

struct GuardDecision: Codable, Equatable {
    let id: String
    let key: String
    let date: Date
}

struct GuardReceipt: Codable, Equatable {
    let token: UUID
    let id: String
    let title: String
}

struct GuardCheck: Codable, Equatable {
    let id: String
    let title: String
    let level: GuardLevel
    let value: String
    let detail: String
    let action: GuardAction
    var entries: [GuardEntry] = []

    init(_ id: String, _ title: String, _ level: GuardLevel, _ value: String, _ detail: String,
         _ action: GuardAction = .none) {
        self.id = id
        self.title = title
        self.level = level
        self.value = value
        self.detail = detail
        self.action = action
    }
}

enum GuardCommand {
    // Only system executables, no shell, no inherited working directory or search path.
    static func run(_ path: String, _ args: [String], timeout: Double = 3) -> String? {
        guard ["/usr/bin", "/usr/sbin", "/usr/libexec", "/usr/libexec/ApplicationFirewall", "/bin", "/sbin"].contains((path as NSString).deletingLastPathComponent),
              timeout > 0 else { return nil }
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        task.currentDirectoryURL = URL(fileURLWithPath: "/")
        task.environment = ["LANG":"C", "LC_ALL":"C", "PATH":"/usr/bin:/bin:/usr/sbin:/sbin"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in finished.signal() }
        do { try task.run() } catch { return nil }
        let end = DispatchTime.now() + timeout
        defer {
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
            try? pipe.fileHandleForReading.close()
        }
        var data = Data(), bytes = [UInt8](repeating: 0, count: 16384)
        var p = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while true {
            guard DispatchTime.now() < end else { return nil }
            let ready = poll(&p, 1, 100)
            if ready < 0 && errno == EINTR { continue }
            guard ready >= 0 else { return nil }
            if ready == 0 { continue }
            let n = read(p.fd, &bytes, bytes.count)
            if n < 0 && errno == EINTR { continue }
            guard n >= 0, data.count + n <= 524288 else { return nil }
            if n == 0 { break }
            data.append(contentsOf: bytes.prefix(n))
        }
        guard finished.wait(timeout: end) == .success, task.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
