import Foundation
import CryptoKit
import Darwin

// Opt-in, content-free connection diagnostics for an installation check.
private let checking = FileManager.default.fileExists(atPath: "check.enabled")
private func report(_ state: String) {
    guard checking else { return }
    try? Data(state.utf8).write(to: URL(filePath: "check.state"), options: .atomic)
}

private let readings = DispatchQueue(label: "MacMonitor.sampler")
private let sampler = Sampler()
private var recent: [Data: Date] = [:]
private func rejected(_ reason: String) -> Data? { report(reason); return nil }

private func response(_ data: Data, phone: P256.Signing.PublicKey, mac: MacKey) -> Data? {
    let ephemeral: P256.KeyAgreement.PublicKey
    do { ephemeral = try Wire.verify(data, phone: phone) }
    catch LinkError.stale { return rejected("clock") }
    catch { return rejected("signature") }
    let id = ephemeral.x963Representation
    guard recent[id] == nil else { return rejected("duplicate") }
    recent = recent.filter { $0.value.timeIntervalSinceNow > -125 }
    recent[id] = .now
    guard let bytes = try? Wire.reply(sampler.sample(), query: data, to: ephemeral, mac: mac) else { return rejected("encryption") }
    guard (82...4096).contains(bytes.count) else { return rejected("length") }
    return bytes
}

// One bounded POST per TLS session. No routing, uploads, redirects or keep-alive.
private func post(_ tls: UnsafeMutableRawPointer) -> Data? {
    let delimiter = Data("\r\n\r\n".utf8)
    var bytes = Data()
    var chunk = [UInt8](repeating: 0, count: 2048)
    let start = ProcessInfo.processInfo.systemUptime
    while bytes.count < 8192, ProcessInfo.processInfo.systemUptime - start < 2 {
        let count = read_tls(tls, &chunk, 2048)
        guard count > 0 else { return nil }
        bytes.append(contentsOf: chunk.prefix(Int(count)))
        guard let end = bytes.range(of: delimiter)?.upperBound else { continue }
        let body = bytes.dropFirst(end)
        guard body.count >= Wire.size else { continue }
        let header = String(decoding: bytes.prefix(end), as: UTF8.self)
        let lines = header.components(separatedBy: "\r\n")
        let sizes = lines.filter { $0.lowercased().hasPrefix("content-length:") }
        guard lines.first == "POST /v1/sample HTTP/1.1", sizes.count == 1,
              sizes[0].lowercased() == "content-length: \(Wire.size)",
              !header.lowercased().contains("transfer-encoding:"), body.count == Wire.size else { return nil }
        return Data(body)
    }
    return nil
}

private func answer(_ fd: Int32, phone: P256.Signing.PublicKey, mac: MacKey) {
    defer { close(fd) }
    var peer = sockaddr_storage()
    var len = socklen_t(MemoryLayout.size(ofValue: peer))
    let identified = withUnsafeMutablePointer(to: &peer) { address in
        address.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &len) == 0 }
    }
    guard identified && same_network(peer) else { return report("off-subnet") }
    // A newly accepted socket may be ready before the iPhone has transmitted its request.
    let flags = fcntl(fd, F_GETFL)
    guard flags >= 0, fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) == 0 else { return report("flags") }
    var timeout = timeval(tv_sec: 3, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    guard let tls = open_tls(fd) else { return report("tls-\(handshake_phase())-\(handshake_status())") }
    defer { close_tls(tls) }
    guard let data = post(tls) else { return report("request-failed") }
    guard let bytes = readings.sync(execute: { response(data, phone: phone, mac: mac) }) else { return }
    let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(bytes.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
    let packet = Data(header.utf8) + bytes
    let sent = packet.withUnsafeBytes { write_tls(tls, $0.baseAddress!, Int32($0.count)) }
    report(sent ? "https-sent" : "https-write-failed")
}

private func serve() throws {
    let mac = try MacKey(dataRepresentation: Data(contentsOf: URL(filePath: "mac.enclave")))
    let phone = try P256.Signing.PublicKey(x963Representation: Data(contentsOf: URL(filePath: "phone.public")))
    func activate(_ name: String) throws -> [Int32] {
        var count = 0
        guard let descriptors = take_sockets(name, &count), count > 0 else { throw LinkError.unavailable }
        defer { free(descriptors) }
        return Array(UnsafeBufferPointer(start: descriptors, count: count))
    }
    guard start_tls() else { throw LinkError.storage }
    let streams = try activate("Telemetry")
    var sockets = streams.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
    signal(SIGPIPE, SIG_IGN)
    // A parallel IPv4/IPv6 connection may complete TCP but send no ClientHello.
    // Never let an idle probe block a second route or a simultaneous widget.
    let slots = DispatchSemaphore(value: 4)
    let workers = DispatchGroup()
    let count = nfds_t(sockets.count)
    while poll(&sockets, count, 12_000) > 0 {
        guard let ready = sockets.first(where: { $0.revents & Int16(POLLIN) != 0 }) else { break }
        let fd = accept(ready.fd, nil, nil)
        guard fd >= 0 else { continue }
        guard slots.wait(timeout: .now()) == .success else { close(fd); continue }
        DispatchQueue.global(qos: .utility).async(group: workers) {
            defer { slots.signal() }
            autoreleasepool { answer(fd, phone: phone, mac: mac) }
        }
    }
    workers.wait()
}

do { try serve() } catch { report("startup"); exit(1) }
