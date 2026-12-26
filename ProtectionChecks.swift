import Foundation

enum ProtectionChecks {
    static func run() -> [GuardCheck] {
        evaluate { GuardCommand.run($0, $1) }
    }

    // Accept complete, known responses only. A changed format, timeout or
    // error must never turn into a green check or leak command output.
    static func evaluate(_ read: (String, [String]) -> String?) -> [GuardCheck] {
        func state(_ id: String, _ title: String, _ output: String?,
                   on: String, off: String, _ enabled: String, _ disabled: String,
                   _ action: GuardAction = .none) -> GuardCheck {
            switch output {
            case on: return GuardCheck(id, title, .pass, "On", enabled, action)
            case off: return GuardCheck(id, title, .review, "Off", disabled, action)
            default: return GuardCheck(id, title, .unknown, "Unverified",
                                       "macOS didn’t confirm this setting. Check again or verify it manually.", action)
            }
        }

        let gatekeeper = state("gatekeeper", "Gatekeeper", read("/usr/sbin/spctl", ["--status"]),
                               on: "assessments enabled", off: "assessments disabled",
                               "macOS assesses downloaded apps before opening them.",
                               "Review which apps can open in Privacy & Security.", .privacy)
        let sip = read("/usr/bin/csrutil", ["status"])
        let integrity: GuardCheck
        if sip?.split(separator: "\n").first == "System Integrity Protection status: unknown (Custom Configuration)." {
            integrity = GuardCheck("sip", "System integrity", .review, "Custom",
                                   "System Integrity Protection has a custom configuration. Verify that you intended this.")
        } else {
            integrity = state("sip", "System integrity", sip,
                              on: "System Integrity Protection status: enabled.",
                              off: "System Integrity Protection status: disabled.",
                              "System Integrity Protection restricts changes to protected macOS files.",
                              "System Integrity Protection is off. Review this change before using macOS Recovery.")
        }
        let root = state("systemVolume", "System volume", read("/usr/bin/csrutil", ["authenticated-root", "status"]),
                         on: "Authenticated Root status: enabled", off: "Authenticated Root status: disabled",
                         "macOS checks the signed system volume at startup.",
                         "Signed system volume verification is off. Review the startup security policy.")
        let vault = read("/usr/bin/fdesetup", ["status"])
        let fileVault: GuardCheck
        if vault?.hasPrefix("FileVault is On.\nEncryption in progress:") == true {
            fileVault = GuardCheck("filevault", "FileVault", .info, "Encrypting",
                                   "Encryption is still in progress. Check FileVault for the current status.", .fileVault)
        } else {
            fileVault = state("filevault", "FileVault", vault,
                              on: "FileVault is On.", off: "FileVault is Off.",
                              "FileVault requires a login credential to unlock the startup disk.",
                              "Consider turning on FileVault to protect your data if your Mac is lost.", .fileVault)
        }
        let incoming = read("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"])
        let firewall: GuardCheck
        if incoming == "Firewall is set to block all non-essential incoming connections. (State = 2)" {
            firewall = GuardCheck("firewall", "Firewall", .pass, "Block all",
                                  "The firewall blocks nonessential incoming connections.", .firewall)
        } else {
            firewall = state("firewall", "Firewall", incoming,
                             on: "Firewall is enabled. (State = 1)", off: "Firewall is disabled. (State = 0)",
                             "The macOS firewall filters incoming connections. Review allowed apps in Options.",
                             "Turn on the firewall to restrict incoming connections to apps and services.", .firewall)
        }
        // Only local status and installed version. 'check' contacts iCloud.
        let malware = xprotect(status: read("/usr/bin/xprotect", ["status", "--json"]),
                               asset: read("/usr/bin/xprotect", ["version", "--json"]))
        return [malware, gatekeeper, integrity, root, fileVault, firewall]
    }

    private struct ScanStatus: Decodable {
        let xprotect_launch_scans: Bool?
        let xprotect_background_scans: Bool?
    }
    private struct InstalledAsset: Decodable {
        let xprotect_bundle_version: String
        let xprotect_bundle_install_date: String?
    }

    private static func xprotect(status: String?, asset: String?) -> GuardCheck {
        let decoder = JSONDecoder()
        let settings = status.flatMap { try? decoder.decode(ScanStatus.self, from: Data($0.utf8)) }
        let installed = asset.flatMap { try? decoder.decode(InstalledAsset.self, from: Data($0.utf8)) }
        let launch = settings?.xprotect_launch_scans
        let background = settings?.xprotect_background_scans
        let version = installed?.xprotect_bundle_version ?? ""
        let valid = (1...10).contains(version.utf8.count) && version.utf8.allSatisfy { (48...57).contains($0) }
            && (UInt64(version) ?? 0) > 0
        var definitions = valid ? "Definitions \(version)" : "Definitions unverified"
        if valid, let date = installed?.xprotect_bundle_install_date, let time = try? Date(date, strategy: .iso8601) {
            definitions += " installed \(time.ISO8601Format().prefix(10))"
        }
        func label(_ flag: Bool?) -> String { flag.map { $0 ? "on" : "off" } ?? "unknown" }
        let detail = "Launch scans \(label(launch)), background scans \(label(background)). \(definitions)."
        if launch == false || background == false {
            return GuardCheck("xprotect", "XProtect", .review, "Scans limited",
                              detail + " Review macOS security updates and device policies.", .updates)
        }
        if launch == true && background == true && valid {
            return GuardCheck("xprotect", "XProtect", .pass, "Scans enabled",
                              detail + " Version freshness and infection status aren’t verified.", .updates)
        }
        return GuardCheck("xprotect", "XProtect", .unknown, "Unverified", detail + " Check Software Update.", .updates)
    }
}
