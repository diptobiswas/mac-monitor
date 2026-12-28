import Foundation
import Security
import os
import CryptoKit

// Never log URLs, peer identifiers, keys, errors with userInfo or readings.
// Bound device diagnostics to a small set of status codes before first success.
private enum LinkCheck {
    static let url = URL.cachesDirectory.appending(path: "monitor.transport")
    static let gate = NSLock()
    nonisolated(unsafe) static var checks = [String]()
    nonisolated(unsafe) static var finished = false
    static func record(_ code: String) {
        #if os(iOS) && !targetEnvironment(simulator)
        gate.lock()
        defer { gate.unlock() }
        guard !finished else { return }
        if code == "ok" { finished = true }
        guard checks.count < 36 || finished else { return }
        checks.append(code)
        try? Data(checks.joined(separator: " ").utf8).write(to: url, options: .atomic)
        #endif
    }
}


// The certificate is delivered only over the paired development channel.
// Limit the trust anchor to this one evaluation of this exact leaf and host.
private final class ServerPin: NSObject, URLSessionTaskDelegate, Sendable {
    let host: String
    let certificate: Data
    private let rejection = OSAllocatedUnfairLock(initialState: false)
    var rejected: Bool { rejection.withLock { $0 } }

    private func reject(_ code: String, _ complete: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        rejection.withLock { $0 = true }
        LinkCheck.record(code)
        complete(.cancelAuthenticationChallenge, nil)
    }

    init(_ host: String, certificate: Data) {
        self.host = host
        self.certificate = certificate
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        LinkCheck.record("challenge")
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host.lowercased() == host.lowercased(),
              let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first, SecCertificateCopyData(leaf) as Data == certificate
        else { reject("pin-mismatch", completionHandler); return }
        guard SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil)
        else { reject("trust-failed", completionHandler); return }
        LinkCheck.record("pinned")
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

extension Connection {
    private func sample(from host: String, signing: PhoneKey, certificate: Data) async throws -> Reading {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.port = Int(Wire.port)
        parts.path = "/v1/sample"
        guard let url = parts.url else { throw LinkError.pairing }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.allowsCellularAccess = false
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.timeoutIntervalForResource = 7
        let pin = ServerPin(host, certificate: certificate)
        let session = URLSession(configuration: config, delegate: pin, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let request = try Wire.Request(phone: signing)
        var post = URLRequest(url: url, timeoutInterval: 5)
        post.httpMethod = "POST"
        post.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        post.httpBody = request.data
        LinkCheck.record(host == mac.host ? "name" : "lan")
        let (bytes, response): (Data, URLResponse)
        do { (bytes, response) = try await session.data(for: post) }
        catch where pin.rejected { throw LinkError.invalid }
        LinkCheck.record("received")
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              (82...4096).contains(bytes.count) else { throw LinkError.empty }
        return try request.open(bytes, macPublic: mac.macPublic)
    }

    func read() async throws -> Reading {
        let signing: PhoneKey
        do { signing = try validatedKey() } catch { throw LinkError.storage }
        guard let certificate = mac.certificate else { throw LinkError.pairing }
        var hosts = [mac.host]
        if let address = mac.address, Self.isLAN(address) { hosts.insert(address, at: 0) }
        var last = LinkError.unavailable
        for host in hosts {
            try Task.checkCancellation()
            do {
                let reading = try await sample(from: host, signing: signing, certificate: certificate)
                LinkCheck.record("ok")
                return reading
            } catch let error as URLError {
                LinkCheck.record("url-\(error.code.rawValue)")
                // A stalled hello can surface as -1200 before there is a certificate to verify.
                if last == .invalid { continue }
                switch error.code {
                case .serverCertificateUntrusted, .serverCertificateHasBadDate,
                     .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot: last = .invalid
                case .secureConnectionFailed, .timedOut: last = .handshake
                case .notConnectedToInternet where last == .unavailable: last = .wifi
                default: break
                }
            } catch let failure as LinkError {
                LinkCheck.record(failure.rawValue)
                if last != .invalid { last = failure }
            }
            catch { LinkCheck.record("auth-failed"); last = .invalid }
        }
        throw last
    }

    static func isLAN(_ host: String) -> Bool {
        let fields = host.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 4 else { return false }
        let parts = fields.compactMap { UInt8($0) }
        guard parts.count == 4, parts.map(String.init).joined(separator: ".") == host else { return false }
        return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) ||
            (parts[0] == 172 && (16...31).contains(parts[1]))
    }
}
