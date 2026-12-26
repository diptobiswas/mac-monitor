import AppKit
import Security

enum ActiveChecks {
    struct ProcessID: Equatable {
        let pid: pid_t
        let started: UInt64
        let name: String
    }

    enum Finding: Equatable {
        case valid, adHoc, unsigned, invalid, unavailable
    }

    static func run() -> [GuardCheck] {
        let pids = NSWorkspace.shared.runningApplications.compactMap {
            $0.activationPolicy == .regular && !$0.isTerminated ? $0.processIdentifier : nil
        }
        let deadline = DispatchTime.now() + 1.5
        return [evaluate(pids, identify: identity, check: validate, expired: { .now() >= deadline })]
    }

    static func identity(_ pid: pid_t) -> ProcessID? {
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size,
              bsd.pbi_uid == getuid(), bsd.pbi_ruid == getuid() else { return nil }
        let name = withUnsafeBytes(of: bsd.pbi_name) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        return ProcessID(pid: pid, started: bsd.pbi_start_tvsec * 1_000_000 + bsd.pbi_start_tvusec, name: name)
    }

    // Request the running code's identity. No Gatekeeper launch, network
    // revocation requests, recursive bundle walk or publisher trust decision.
    static func validate(_ pid: pid_t) -> Finding {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid),
                          kSecGuestAttributeDynamicCode as String: NSNumber(value: true)] as CFDictionary
        let result = SecCodeCopyGuestWithAttributes(nil, attributes, [], &code)
        guard result == errSecSuccess, let code else { return .unavailable }
        let status = SecCodeCheckValidity(code, .noNetworkAccess, nil)
        guard status == errSecSuccess else { return classify(status) }
        var representation: SecStaticCode?, metadata: CFDictionary?
        guard SecCodeCopyStaticCode(code, [], &representation) == errSecSuccess, let representation,
              SecCodeCopySigningInformation(representation, [], &metadata) == errSecSuccess,
              let flags = (metadata as? [String: Any])?[kSecCodeInfoFlags as String] as? NSNumber
        else { return .unavailable }
        return classify(status, flags: flags.uint32Value)
    }

    static func classify(_ status: OSStatus, flags: UInt32 = 0) -> Finding {
        switch status {
        case errSecSuccess: return flags & SecCodeSignatureFlags.adhoc.rawValue == 0 ? .valid : .adHoc
        case errSecCSUnsigned: return .unsigned
        case errSecCSGuestInvalid, errSecCSSignatureFailed, errSecCSStaticCodeChanged,
             errSecCSInfoPlistFailed, errSecCSBadResource, errSecCSSignatureInvalid: return .invalid
        default: return .unavailable
        }
    }

    static func evaluate(_ pids: [pid_t], identify: (pid_t) -> ProcessID?,
                         check: (pid_t) -> Finding, expired: () -> Bool) -> GuardCheck {
        var valid = 0, local = 0, review = [String]()
        for pid in pids.prefix(64) {
            if expired() { break }
            guard let process = identify(pid) else { continue }
            let finding = check(pid)
            // A PID may have exited or been reused during validation.
            guard identify(pid) == process else { continue }
            switch finding {
            case .valid: valid += 1
            case .adHoc: local += 1
            case .unsigned, .invalid:
                let name = String(process.name.unicodeScalars.prefix(32).filter {
                    CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0)
                })
                let issue = finding == .unsigned ? "unsigned" : "signature check failed"
                review.append("\(name) (PID \(pid)) · \(issue)")
            case .unavailable: break
            }
        }
        let missing = pids.count - valid - local - review.count
        var detail = [pids.isEmpty ? "No regular apps were visible." :
            "\(valid + local) of \(pids.count) running apps passed the macOS signature check. This excludes background helpers and does not establish safety or publisher trust."]
        if missing > 0 { detail.append("\(missing) could not be checked. An app may have closed, access may be limited or the scan limit may have been reached.") }
        if local > 0 { detail.append("\(local) signed ad hoc, common for local builds.") }
        if !review.isEmpty {
            detail.append("Review the source of these apps. Local builds and updates can affect results.")
            detail += review
        }
        let level: GuardLevel
        let value: String
        if !review.isEmpty { level = .review; value = "\(review.count) to review" }
        else if pids.isEmpty || missing > 0 { level = .unknown; value = pids.isEmpty ? "Unavailable" : "Incomplete" }
        else if local > 0 { level = .info; value = "\(local) ad hoc" }
        else { level = .pass; value = "\(valid) valid" }
        return GuardCheck("active", "Running apps", level, value, detail.joined(separator: "\n"), review.isEmpty ? .none : .applications)
    }
}
