import CoreWLAN
import Foundation

func testServiceChecks() {
    let gate = DispatchSemaphore(value:0)
    let delayed = WirelessRead {
        gate.wait()
        return ServiceChecks.wireless(.wpa3Personal)
    }
    let late = ServiceChecks.wifiResult(delayed,until:.now()+0.01)
    precondition(late.id == "wifi" && late.level == .unknown && late.value == "Timed out")
    gate.signal()
    precondition(ServiceChecks.wifiResult(delayed,until:.now()+3).level == .pass)
    let process = "p100\0cExample Server\0"
    func record(_ host: String) -> String { "\nf12\0n\(host)\0" }
    func assess(_ output: String?, previous: [String: String]? = nil,
                path: String? = "/private/example/Example Server") -> ServiceChecks.Result {
        ServiceChecks.listeners(output, previous: previous) { _ in path }
    }
    let local = process + record("127.42.3.4:22") + record("[::1]:445") + record("[::ffff:127.0.0.1]:5900")
    let loopback = assess(local)
    precondition(loopback.inventory?.isEmpty == true && loopback.checks[1].level == .pass)
    let initial = process + record("*:8000") + record("[::]:8000") + record("0.0.0.0:8000")
    let first = assess(initial)
    precondition(first.inventory?.count == 1 && first.checks[0].level == .info)
    precondition(first.checks[0].detail.contains("Example Server (8000)") && !first.checks[0].detail.contains("private"))
    precondition(first.inventory?.allSatisfy { Data(base64Encoded: $0.key)?.count == 32 && $0.value == "1" } == true)
    let restart = assess(initial.replacingOccurrences(of: "p100", with: "p200"), previous: first.inventory)
    precondition(restart.inventory == first.inventory && restart.checks[0].level == .pass)
    let replaced = assess(initial, previous: first.inventory, path: "/other/Example Server")
    precondition(replaced.checks[0].level == .review)
    let more = initial + record("[fe80::2%en0]:9000") + "\np300\0cSecond\0" + record("192.0.2.10:9100")
    let changed = assess(more, previous: first.inventory)
    precondition(changed.inventory?.count == 3 && changed.checks[0].level == .review)
    precondition(changed.checks[0].detail.contains("9000") && !changed.checks[0].detail.contains("192.0.2.10"))
    precondition(assess(more, previous: first.inventory).checks[0].level == .review)
    precondition(assess(more, previous: changed.inventory).checks[0].level == .pass)
    precondition(assess(local, previous: changed.inventory).checks[0].level == .pass)
    let fallback = assess(initial, path: nil)
    precondition(fallback.checks[0].detail.contains("Example Server (8000)"))
    for port in [22, 445, 3031, 3283, 5900] {
        let report = assess(process + record("*:\(port)"))
        precondition(report.checks[1].level == .review && report.checks[1].action == .sharing)
        precondition(report.checks[1].detail.contains("(\(port))"))
    }

    for invalid: String? in [nil, "", process, "unexpected", process + record("garbage:25"),
                             process + record("*:65536"), process + record("*:0"),
                             process + record("127.0.0.1:12->192.0.2.2:22"),
                             String(initial.dropLast()), initial + "\np999\0cMissing\0"] {
        let result = assess(invalid, previous: first.inventory)
        precondition(result.inventory == nil && result.checks.allSatisfy { $0.level == .unknown })
    }
    let partial = assess(initial + record("*:22") + record("bad:1"), previous: first.inventory)
    precondition(partial.inventory == nil && partial.checks.allSatisfy { $0.level == .review })
    let many = process + (8100...8116).map { record("*:\($0)") }.joined()
    let overflow = assess(many, previous: first.inventory)
    precondition(overflow.inventory?.count == 17 && overflow.checks[0].level == .review && overflow.checks[0].detail.contains("8116"))
    for mode: CWSecurity in [.none, .WEP, .dynamicWEP, .wpaPersonal, .wpaEnterprise, .wpaPersonalMixed, .wpaEnterpriseMixed] {
        precondition(ServiceChecks.wireless(mode).level == .review)
    }
    for mode: CWSecurity in [.wpa2Personal, .wpa2Enterprise, .wpa3Personal, .wpa3Enterprise, .wpa3Transition] {
        precondition(ServiceChecks.wireless(mode).level == .pass)
    }
    precondition(ServiceChecks.wireless(.OWE).level == .info)
    precondition(ServiceChecks.wireless(.oweTransition).level == .info)
    precondition(ServiceChecks.wireless(.unknown).level == .unknown)
}
