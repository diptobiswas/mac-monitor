import CoreWLAN
import Darwin
import Foundation
import Network

struct Traffic: Codable {
    var name = "Offline"
    var interface = ""
    var down: Double?
    var up: Double?
    var received: UInt64 = 0
    var sent: UInt64 = 0
    var since = Date()
    var ssid: String?
    var security: String?
    var rssi: Int?
    var noise: Int?
    var link: Double?
    // A tunnel appears in the active path. This is not a security assertion.
    var vpn = false
}

struct InterfaceCounter {
    let received: UInt64
    let sent: UInt64
}

struct TrafficWindow {
    private var first: InterfaceCounter?
    private var previous: InterfaceCounter?
    private var lastTime = 0.0
    private var since = Date()

    mutating func update(_ traffic: inout Traffic, counters: InterfaceCounter, time: Double, date: Date) {
        let elapsed = time - lastTime
        defer {
            previous = counters
            lastTime = time
        }
        guard let origin = first, let last = previous, elapsed > 0, elapsed <= 12,
              counters.received >= last.received, counters.sent >= last.sent else {
            first = counters
            since = date
            traffic.since = date
            traffic.received = 0
            traffic.sent = 0
            traffic.down = nil
            traffic.up = nil
            return
        }
        traffic.since = since
        traffic.received = counters.received - origin.received
        traffic.sent = counters.sent - origin.sent
        traffic.down = Double(counters.received - last.received) / elapsed
        traffic.up = Double(counters.sent - last.sent) / elapsed
    }
}

// NWPath can list one interface twice for IPv4 and IPv6. Follow its preferred
// physical interface only. Tunnel and underlying traffic must never be summed.
private struct MonitorRoute {
    var name = "Checking…"
    var interface = ""
    var index = 0
    var tunnel = false

    init() {}

    init(_ path: NWPath) {
        guard path.status == .satisfied else { name = "Offline"; return }
        let used = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }
        tunnel = used.contains { item in
            ["utun", "ipsec", "ppp", "tun"].contains(where: { item.name.hasPrefix($0) })
        }
        guard let device = used.first(where: {
            $0.type == .wifi || $0.type == .wiredEthernet || $0.type == .cellular
        }) else {
            name = tunnel ? "Tunnel" : "Connected"
            return
        }
        index = device.index
        interface = device.name
        switch device.type {
        case .wifi: name = "Wi-Fi"
        case .wiredEthernet: name = "Ethernet"
        default: name = "Cellular"
        }
    }
}

// Call read and reset on the serial sampler queue. Only the path callback crosses queues.
final class NetworkReader {
    private let monitor = NWPathMonitor()
    private let routeQueue = DispatchQueue(label: "MacMonitor.path", qos: .utility)
    private var route = MonitorRoute()
    private var generation: UInt64 = 0
    private var lastGeneration: UInt64 = 0
    private var window = TrafficWindow()
    private var buffer = [UInt8](repeating: 0, count: 16_384)
    private let wireless = WirelessDetails()

    init(changed: (() -> Void)? = nil) {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.route = MonitorRoute(path)
            if let self, self.generation > 0 { changed?() }
            self?.generation &+= 1
        }
        monitor.start(queue: routeQueue)
    }

    deinit { monitor.cancel() }

    func reset() {
        window = TrafficWindow()
        wireless.reset()
    }

    func read(detail: Bool) -> Traffic {
        let (current, revision) = routeQueue.sync { (route, generation) }
        if revision != lastGeneration {
            reset()
            lastGeneration = revision
        }
        var result = Traffic(name: current.name, interface: current.interface, vpn: current.tunnel)
        guard current.index > 0 else { return result }
        let sample = counters(index: current.index)
        let now = ProcessInfo.processInfo.systemUptime
        if let sample {
            window.update(&result, counters: sample, time: now, date: Date())
        } else {
            reset()
        }
        if detail { wireless.apply(to:&result) } else { wireless.reset() }
        return result
    }

    // NET_RT_IFLIST2 supports filtering by interface index. Its if_data64
    // counters survive transfers beyond the 4 GiB boundary of getifaddrs.
    private func counters(index: Int) -> InterfaceCounter? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)]
        var size = buffer.count
        let status = buffer.withUnsafeMutableBytes { ptr in
            sysctl(&mib, 6, ptr.baseAddress, &size, nil, 0)
        }
        guard status == 0, size <= buffer.count else {
            if errno == ENOMEM && buffer.count < 262_144 {
                buffer = [UInt8](repeating: 0, count: buffer.count * 2)
                return counters(index: index)
            }
            return nil
        }
        return buffer.withUnsafeBytes { bytes -> InterfaceCounter? in
            var i = 0
            while i + 4 <= size {
                let length = Int(bytes.loadUnaligned(fromByteOffset: i, as: UInt16.self))
                guard length >= 4, length <= size - i else { return nil }
                if bytes[i + 3] == RTM_IFINFO2 && length >= MemoryLayout<if_msghdr2>.size {
                    let entry = bytes.loadUnaligned(fromByteOffset: i, as: if_msghdr2.self)
                    if entry.ifm_index == index {
                        return InterfaceCounter(received: entry.ifm_data.ifi_ibytes, sent: entry.ifm_data.ifi_obytes)
                    }
                }
                i += length
            }
            return nil
        }
    }

}

// A synchronous CoreWLAN call can stall inside the system Wi-Fi service.
// Only consume its value after the completion barrier. A caller can leave
// immediately without blocking the renderer pipe or unrelated security work.
final class WirelessRead<Value> {
    private let done = DispatchGroup()
    private var value:Value?
    init(_ read:@escaping () -> Value) {
        DispatchQueue.global(qos:.utility).async(group:done) { self.value = read() }
    }
    func result(until deadline:DispatchTime) -> Value? {
        guard done.wait(timeout:deadline) == .success else { return nil }
        return value
    }
}

final class WirelessDetails {
    private var wifi: (time: Double, data: Traffic)?
    private var pending: WirelessRead<Traffic>?
    private var requestedAt: Double = 0
    private var requestedRoute: (String,Date)?
    func reset() { wifi=nil; requestedRoute=nil }
    func apply(to result:inout Traffic) {
        guard result.name == "Wi-Fi" else { reset(); return }
        let now=ProcessInfo.processInfo.systemUptime
        if let previous=wifi, previous.data.interface != result.interface ||
            previous.data.since != result.since || now-previous.time >= 5 { reset() }
        if wifi == nil {
            // One outstanding request even across route resets. Discard late
            // metadata instead of attaching it to another connection.
            if pending == nil {
                let name = result.interface
                requestedAt = now
                requestedRoute = (name,result.since)
                pending = WirelessRead { Self.wirelessInfo(name) }
            }
            guard var details = pending?.result(until:.now() + .milliseconds(35)) else { return }
            pending = nil
            guard let route = requestedRoute, route.0 == result.interface, route.1 == result.since,
                  now - requestedAt < 5 else { return }
            details.since=result.since
            details.interface=result.interface
            wifi=(requestedAt,details)
        }
        result.ssid = wifi?.data.ssid
        result.security = wifi?.data.security
        result.rssi = wifi?.data.rssi
        result.noise = wifi?.data.noise
        result.link = wifi?.data.link
    }

    private static func wirelessInfo(_ name: String) -> Traffic {
        var info = Traffic()
        guard let device = CWWiFiClient.shared().interface(withName: name) else { return info }
        info.ssid = device.ssid()
        let signal = device.rssiValue(), noise = device.noiseMeasurement(), link = device.transmitRate()
        if signal < 0 { info.rssi = signal }
        if noise < 0 { info.noise = noise }
        if link > 0 && link.isFinite { info.link = link }
        switch device.security() {
        case .none: info.security = "Open"
        case .WEP: info.security = "WEP"
        case .dynamicWEP: info.security = "Dynamic WEP"
        case .wpaPersonal: info.security = "WPA Personal"
        case .wpaPersonalMixed: info.security = "WPA Mixed"
        case .wpa2Personal: info.security = "WPA2 Personal"
        case .wpa3Personal: info.security = "WPA3 Personal"
        case .wpa3Transition: info.security = "WPA2/WPA3"
        case .wpaEnterprise: info.security = "WPA Enterprise"
        case .wpaEnterpriseMixed: info.security = "WPA Enterprise Mixed"
        case .wpa2Enterprise: info.security = "WPA2 Enterprise"
        case .wpa3Enterprise: info.security = "WPA3 Enterprise"
        case .OWE: info.security = "Enhanced Open"
        case .oweTransition: info.security = "Enhanced Open Transition"
        default: break
        }
        return info
    }
}

final class SpeedTest {
    private var task: Process?
    private var completion: ((String) -> Void)?

    deinit { if let task, task.isRunning { task.terminate() } }

    func start(completion: @escaping (String) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard task == nil else { completion("Test already running"); return }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
        process.arguments = ["-c", "-M", "15"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            completion("Speed test unavailable")
            return
        }
        self.completion = completion
        task = process
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let message = process.terminationStatus == 0 ? SpeedTest.summary(data) : "Speed test failed"
            DispatchQueue.main.async { [weak self] in
                if self?.task === process { self?.finish(message) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak process] in
            guard let process, self?.task === process else { return }
            self?.finish("Speed test timed out")
        }
    }

    func cancel() {
        dispatchPrecondition(condition: .onQueue(.main))
        finish("Test cancelled")
    }

    private func finish(_ message: String) {
        if let task, task.isRunning { task.terminate() }
        let callback = completion
        task = nil
        completion = nil
        callback?(message)
    }

    static func summary(_ data: Data) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["error_domain"] == nil,
              let down = json["dl_throughput"] as? Double, let up = json["ul_throughput"] as? Double,
              down.isFinite, up.isFinite, down >= 0, up >= 0 else { return "Speed test incomplete" }
        var text = String(format: "↓ %.1f  ↑ %.1f Mbps", down / 1e6, up / 1e6)
        if let latency = json["base_rtt"] as? Double, latency > 0, latency.isFinite {
            text += String(format: " · %.0f ms", latency)
        }
        return text
    }
}
