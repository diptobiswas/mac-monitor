// Compile only with Shared/{Reading,Refresh,WidgetSchedule}.swift. The storage
// and transport below are in-memory fixtures. No device, secrets or network.
import Foundation
import os

private enum Unreachable: Error { case offline }

struct Connection {
    static let probe = OSAllocatedUnfairLock(initialState: (count: 0, online: true))
    func read() async throws -> Reading {
        let online = Self.probe.withLock { state in
            state.count += 1
            return state.online
        }
        try await Task.sleep(for: .milliseconds(80))
        guard online else { throw Unreachable.offline }
        return Reading(date: .now, chip: "Fixture", cores: [50,40], usedRAM: nil, totalRAM: 0, swap: nil,
                       diskFree: nil, diskTotal: nil, battery: 60, plugged: false, charging: false,
                       thermal: "Normal", uptime: 300)
    }
}

enum Vault {
    static let data = OSAllocatedUnfairLock(initialState: [String: Data]())
    static func save<T: Encodable>(_ name: String, _ value: T) throws {
        let encoded = try JSONEncoder().encode(value)
        data.withLock { $0[name] = encoded }
    }
    static func load<T>(_ name: String, as type: T.Type) throws -> T? where T: Decodable {
        guard let record = data.withLock({ $0[name] }) else { return nil }
        return try JSONDecoder().decode(type, from: record)
    }
    static func load(_ name: String, as type: Connection.Type) throws -> Connection? { Connection() }
    static var latest: Reading? { try? load("cached", as: Reading.self) }
    static func remember(_ value: Reading) throws { try save("cached", value) }
}

@main struct WidgetFetchChecks {
    static func main() async throws {
        let provider = WidgetFetch.shared
        async let small = provider.snapshot()
        async let medium = provider.snapshot()
        let (one, two) = await (small, medium)
        precondition(one.source == .widget && one.reading == two.reading && one.reading != nil)
        precondition(Connection.probe.withLock { $0.count } == 1)
        let reused = await provider.snapshot()
        precondition(reused.source == .shared && reused.reading == one.reading)
        precondition(Connection.probe.withLock { $0.count } == 1)
        // A tap bypasses reuse, but the ensuing timeline request never duplicates it.
        _ = try await RefreshMonitor().perform()
        let tap = await provider.snapshot()
        precondition(tap.source == .button && tap.reading!.date > one.reading!.date)
        precondition(Connection.probe.withLock { $0.count } == 2)
        Connection.probe.withLock { $0.online = false }
        for expected in [1, 2, 3, 3] {
            let fail = await provider.snapshot(manual: true)
            precondition(fail.offline && fail.misses == expected && fail.reading == tap.reading)
            let following = await provider.snapshot()
            precondition(following.offline && following.misses == expected && following.reading == tap.reading)
        }
        precondition(Connection.probe.withLock { $0.count } == 6)
        Connection.probe.withLock { $0.online = true }
        let recovered = await provider.snapshot(manual: true)
        precondition(!recovered.offline && recovered.misses == 0 && recovered.reading!.date > tap.reading!.date)
        print("Verified joined requests, tap bypass, cache reuse, offline retention, capped retries and recovery.")
    }
}
