import Foundation

func testProtectionChecks() {
    let scans = "/usr/bin/xprotect status --json"
    let version = "/usr/bin/xprotect version --json"
    let gatekeeper = "/usr/sbin/spctl --status"
    let sip = "/usr/bin/csrutil status"
    let volume = "/usr/bin/csrutil authenticated-root status"
    let vault = "/usr/bin/fdesetup status"
    let firewall = "/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate"
    let enabled = [
        scans: #"{"xprotect_launch_scans":true,"xprotect_background_scans":true}"#,
        version: #"{"xprotect_bundle_version":"5380","xprotect_bundle_install_date":"2026-12-19T04:28:21Z"}"#,
        gatekeeper: "assessments enabled",
        sip: "System Integrity Protection status: enabled.",
        volume: "Authenticated Root status: enabled",
        vault: "FileVault is On.",
        firewall: "Firewall is enabled. (State = 1)"
    ]
    func evaluate(_ fixture: [String: String]) -> [String: GuardCheck] {
        var requests = Set<String>()
        let results = ProtectionChecks.evaluate { path, args in
            let request = ([path] + args).joined(separator: " ")
            precondition(requests.insert(request).inserted)
            return fixture[request]
        }
        precondition(requests == Set(enabled.keys))
        return Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
    }
    let passing = evaluate(enabled)
    precondition(passing.count == 6 && passing.values.allSatisfy { $0.level == .pass })
    precondition(passing["xprotect"]!.detail.contains("5380 installed 2026-12-19"))
    precondition(evaluate([:]).values.allSatisfy { $0.level == .unknown })
    let unexpected = evaluate(enabled.mapValues { $0 + "\nPRIVATE DATA" })
    precondition(unexpected.values.allSatisfy { $0.level == .unknown && !$0.detail.contains("PRIVATE DATA") })

    let off = evaluate([
        scans: #"{"xprotect_launch_scans":false}"#,
        gatekeeper: "assessments disabled",
        sip: "System Integrity Protection status: disabled.",
        volume: "Authenticated Root status: disabled",
        vault: "FileVault is Off.",
        firewall: "Firewall is disabled. (State = 0)"
    ])
    precondition(off.values.allSatisfy { $0.level == .review })
    func changed(_ key: String, _ output: String?, _ id: String) -> GuardCheck {
        var fixture = enabled
        fixture[key] = output
        return evaluate(fixture)[id]!
    }
    precondition(changed(sip, "System Integrity Protection status: unknown (Custom Configuration).\nConfiguration:", "sip").level == .review)
    precondition(changed(vault, "FileVault is On.\nEncryption in progress: 15%", "filevault").level == .info)
    precondition(changed(firewall, "Firewall is set to block all non-essential incoming connections. (State = 2)", "firewall").level == .pass)
    precondition(changed(firewall, "Firewall is enabled. (State = 0)", "firewall").level == .unknown)
    precondition(changed(scans, #"{"xprotect_launch_scans":true,"xprotect_background_scans":false}"#, "xprotect").level == .review)
    for output in [nil, "{}", #"{"xprotect_launch_scans":true}"#,
                   #"{"xprotect_launch_scans":1,"xprotect_background_scans":true}"#] {
        precondition(changed(scans, output, "xprotect").level == .unknown)
    }
    for output in [nil, "{}", #"{"xprotect_bundle_version":"0"}"#,
                   #"{"xprotect_bundle_version":"PRIVATE DATA"}"#] {
        let result = changed(version, output, "xprotect")
        precondition(result.level == .unknown && !result.detail.contains("PRIVATE DATA"))
    }
}
