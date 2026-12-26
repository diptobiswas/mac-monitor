import CoreWLAN
import CryptoKit
import Darwin
import Foundation

enum ServiceChecks {
    typealias Result = (checks: [GuardCheck], inventory: [String: String]?)

    static func run(previous: [String: String]?) -> Result {
        // Request only TCP listeners, with numeric addresses and NUL-delimited fields.
        // No DNS, peer enumeration, probes, SSIDs or location requests.
        let output = GuardCommand.run("/usr/sbin/lsof", ["-blnP", "-a", "-iTCP", "-sTCP:LISTEN", "-F0pcn"])
        return listeners(output, previous: previous, started:{ ActiveChecks.identity($0)?.started }, executable:path)
    }

    static func readWiFi() -> GuardCheck {
        if let radio = CWWiFiClient.shared().interface(), radio.powerOn(), radio.serviceActive(),
           radio.wlanChannel() != nil {
            return wireless(radio.security())
        }
        return wireless(.unknown)
    }

    static func wifiResult(_ read:WirelessRead<GuardCheck>, until deadline:DispatchTime) -> GuardCheck {
        read.result(until:deadline) ?? GuardCheck("wifi","Wi-Fi encryption",.unknown,"Timed out",
            "macOS didn’t return the Wi-Fi security mode in time. The other checks ran independently.",.network)
    }

    private struct Listener {
        let key: String
        let name: String
        let port: UInt16
        let context: String
        let process: ServiceProcess?
    }

    private static func path(_ pid:pid_t) -> String? {
        var buffer = [CChar](repeating:0,count:4096)
        guard proc_pidpath(pid,&buffer,UInt32(buffer.count)) > 0 else { return nil }
        return String(validatingUTF8:buffer)
    }

    private static func fingerprint(_ port:UInt16, _ identity:String) -> String {
        Data(SHA256.hash(data:Data("tcp/\(port)/\(identity)".utf8))).base64EncodedString()
    }

    // A runtime such as node is rarely enough to recognize a listener.
    // Match only the current user's live launchd job and a same-named user
    // plist. This is context, never permission to trust either item.
    static func linkJobs(_ checks:inout [GuardCheck], listing:String,
                         identify:(pid_t)->ActiveChecks.ProcessID? = ActiveChecks.identity,
                         executable:(pid_t)->String? = path) {
        guard let services = checks.firstIndex(where:{ $0.id == "listeners" }),
              let jobs = checks.firstIndex(where:{ $0.id == "startup" }) else { return }
        var labels = [pid_t:String]()
        for line in listing.split(separator:"\n") {
            let fields = line.split(separator:"\t",omittingEmptySubsequences:false)
            guard fields.count == 3, let pid = pid_t(fields[0]), pid > 0,
                  (1...80).contains(fields[2].utf8.count),
                  fields[2].utf8.allSatisfy({ b in
                      switch b {
                      case 45,46,48...57,65...90,95,97...122: return true
                      default: return false
                      }
                  }) else { continue }
            labels[pid] = String(fields[2])
        }
        let files = Dictionary(uniqueKeysWithValues:checks[jobs].entries.enumerated().map { ($1.key,$0) })
        for i in checks[services].entries.indices {
            let entry = checks[services].entries[i]
            guard let target = entry.process, let name = labels[target.pid],
                  let file = executable(target.pid), fingerprint(target.port,file) == entry.key,
                  identify(target.pid)?.started == target.started else { continue }
            checks[services].entries[i].note += "\nJob · " + name
            // Same raw filename key as StartupChecks for the user's LaunchAgents.
            let key = Data(SHA256.hash(data:Data("0/\(name).plist".utf8))).base64EncodedString()
            guard let j = files[key] else { continue }
            checks[services].entries[i].relatedKey = key
            if checks[jobs].entries[j].relatedKey == nil {
                checks[jobs].entries[j].relatedKey = entry.key
                checks[jobs].entries[j].note += "\nSame job name · " + entry.title
            }
        }
    }

    // On demand, check the running code in place. Never run the binary.
    // Both the start time and executable must still match after validation.
    static func inspect(_ entry:GuardEntry, identify:(pid_t)->ActiveChecks.ProcessID? = ActiveChecks.identity,
                        executable:(pid_t)->String? = path,
                        check:(pid_t)->ActiveChecks.Finding = ActiveChecks.validate) -> String {
        let missing = "The process changed or is no longer visible. Check again for a fresh list."
        guard let target = entry.process else { return missing }
        func matches() -> Bool {
            guard let file = executable(target.pid), fingerprint(target.port,file) == entry.key else { return false }
            return identify(target.pid)?.started == target.started
        }
        guard matches() else { return missing }
        let result = check(target.pid)
        guard matches() else { return missing }
        switch result {
        case .valid: return "The running code passed its signature check. Confirm you meant to run this service."
        case .adHoc: return "Locally signed. The signature can’t verify a publisher. This is common for development tools."
        case .unsigned: return "This process is unsigned. Check where it came from before recognizing it."
        case .invalid: return "Signature check failed. Leave this flagged and verify the source of the app."
        case .unavailable: return "macOS couldn’t verify this process. Leave it flagged if you’re unsure."
        }
    }

    static func listeners(_ output: String?, previous: [String: String]?,
                          started: (pid_t) -> UInt64? = { _ in nil },
                          executable: (pid_t) -> String?) -> Result {
        // lsof emits p<PID> + c<command>, then one f<fd> + n<address>:<port> per socket.
        // A missing or truncated response must never erase the accepted inventory.
        let text = output ?? ""
        var complete = text.hasSuffix("\0")
        var owner: (pid: pid_t, command: String)?
        var currentIdentity: String?
        var sawSocket = false
        var inventory = [String: String](), services = [Listener]()
        // Ignore any unterminated last record rather than interpreting a partial port.
        for line in text.components(separatedBy: "\0\n").dropLast(complete ? 0 : 1) {
            let fields = line.split(separator: "\0")
            guard fields.count == 2 else { complete = false; owner = nil; continue }
            if fields[0].first == "p" {
                if owner != nil && !sawSocket { complete = false }
                owner = nil
                currentIdentity = nil
                sawSocket = false
                guard let pid = pid_t(fields[0].dropFirst()), pid > 0, fields[1].first == "c" else {
                    complete = false
                    continue
                }
                owner = (pid, String(fields[1].dropFirst()))
                continue
            }
            let socket = fields[1].dropFirst()
            guard let owner, fields[0].first == "f", fields[1].first == "n",
                  let colon = socket.lastIndex(of: ":"),
                  let port = UInt16(socket[socket.index(after: colon)...]), port > 0,
                  let local = isLoopback(socket[..<colon]) else { complete = false; continue }
            sawSocket = true
            if local { continue }
            // Some system processes expose only a short command name. Never display paths.
            let identity = currentIdentity ?? executable(owner.pid) ?? owner.command
            currentIdentity = identity
            guard let leaf = identity.split(separator: "/").last else { complete = false; continue }
            let name = leaf.prefix(24).filter { $0.isLetter || $0.isNumber || " ._-".contains($0) }
            // Coalesce dual-stack listeners and survive PID changes. Persist only opaque keys.
            let key = fingerprint(port,identity)
            if inventory.updateValue("1", forKey: key) == nil {
                let bundle = identity.split(separator:"/").first { $0.hasSuffix(".app") }
                let app = bundle.map { String($0.dropLast(4).prefix(42).filter { $0.isLetter || $0.isNumber || " ._-".contains($0) }) }
                let context = [app, "PID \(owner.pid)"].compactMap { $0 }.joined(separator:" · ")
                let target = started(owner.pid).map { ServiceProcess(pid:owner.pid,started:$0,port:port) }
                services.append(Listener(key:key, name:name.isEmpty ? "Process" : String(name), port:port, context:context, process:target))
                if services.count > 1024 { complete = false; break }
            }
        }
        complete = complete && sawSocket
        services.sort { ($0.port, $0.name) < ($1.port, $1.name) }
        let added = previous.map { old in services.filter { old[$0.key] == nil } } ?? []
        let level: GuardLevel = !added.isEmpty ? .review : !complete ? .unknown : previous == nil ? .info : .pass
        let value = !added.isEmpty ? "\(added.count) new of \(services.count)" :
            !complete ? "Incomplete" : "\(services.count) listening"
        let visible = added.isEmpty ? services : added
        let names = visible.map { "\($0.name) (\($0.port))" }
        let list = names.isEmpty ? "" : (added.isEmpty ? "" : "New or changed · ") +
            names.joined(separator: "\n") + "\n\n"
        let scope: String
        if !complete {
            scope = "Incomplete TCP reading. The previous baseline stays in place."
        } else {
            scope = "Visible TCP listeners beyond localhost. The firewall can still block access."
        }
        var check = GuardCheck("listeners", "Listening services", level, value, list + scope, .firewall)
        check.entries = visible.map {
            GuardEntry(key:$0.key, title:"\($0.name) · TCP \($0.port)", note:$0.context,process:$0.process)
        }

        let known: [UInt16: String] = [22: "SSH", 445: "File sharing", 3031: "Remote Apple Events",
                                       3283: "Remote Desktop", 5900: "Screen sharing"]
        let ports = Set(services.map(\.port)).sorted().compactMap { port in known[port].map { "\($0) (\(port))" } }
        var sharing: GuardCheck
        if ports.isEmpty {
            sharing = GuardCheck("sharing", "Remote access ports", complete ? .pass : .unknown,
                                 complete ? "None seen" : "Incomplete",
                                 "Checks visible TCP listeners on ports 22, 445, 3031, 3283 and 5900 beyond localhost. Other ports and outbound sessions aren’t covered.", .sharing)
        } else {
            sharing = GuardCheck("sharing", "Remote access ports", .review, "\(ports.count) to review",
                                 ports.joined(separator: ", ") + ". These are common port uses. Review Sharing and turn off anything you don’t need.", .sharing)
            sharing.entries = services.compactMap { service in
                guard let usage = known[service.port] else { return nil }
                return GuardEntry(key:service.key, title:"\(service.name) · TCP \(service.port)",
                                  note:"Often used for \(usage) · " + service.context,process:service.process)
            }
        }
        return ([check, sharing], complete ? inventory : nil)
    }

    private static func isLoopback(_ host: Substring) -> Bool? {
        if host == "*" { return false }
        var ipv4 = in_addr(), ipv6 = in6_addr()
        if inet_pton(AF_INET, String(host), &ipv4) == 1 {
            return UInt32(bigEndian: ipv4.s_addr) >> 24 == 127
        }
        guard host.first == "[", host.last == "]" else { return nil }
        let address = String(host.dropFirst().dropLast().prefix { $0 != "%" })
        guard inet_pton(AF_INET6, address, &ipv6) == 1 else { return nil }
        return withUnsafeBytes(of: ipv6) { bytes in
            (bytes.prefix(15).allSatisfy { $0 == 0 } && bytes[15] == 1) ||
            (bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10] == 255 && bytes[11] == 255 && bytes[12] == 127)
        }
    }

    static func wireless(_ security: CWSecurity) -> GuardCheck {
        func result(_ level: GuardLevel, _ mode: String, _ detail: String) -> GuardCheck {
            GuardCheck("wifi", "Wi-Fi encryption", level, mode, detail, .network)
        }
        let encrypted = "The current Wi-Fi link uses encryption. This checks the link to the access point only."
        let legacy = "An older Wi-Fi mode is in use. Prefer a trusted network with WPA3 or WPA2."
        switch security {
        case .none: return result(.review, "Open", "This Wi-Fi link is unencrypted. Switch to a trusted network.")
        case .WEP, .dynamicWEP: return result(.review, "WEP", legacy)
        case .wpaPersonal, .wpaEnterprise: return result(.review, "WPA", legacy)
        case .wpaPersonalMixed, .wpaEnterpriseMixed: return result(.review, "WPA mixed", legacy)
        case .wpa2Personal, .wpa2Enterprise: return result(.pass, "WPA2", encrypted)
        case .wpa3Personal, .wpa3Enterprise: return result(.pass, "WPA3", encrypted)
        case .wpa3Transition: return result(.pass, "WPA2/WPA3", encrypted)
        case .OWE, .oweTransition:
            return result(.info, "Enhanced Open", "This Wi-Fi mode does not verify the identity of the access point.")
        default:
            return result(.unknown, "Unavailable", "Wi-Fi may be disconnected or macOS could not identify its security mode.")
        }
    }
}
