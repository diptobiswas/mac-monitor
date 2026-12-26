import Security

func testActiveChecks() {
    typealias A = ActiveChecks
    precondition(A.classify(errSecSuccess) == .valid)
    precondition(A.classify(errSecSuccess, flags: SecCodeSignatureFlags.adhoc.rawValue) == .adHoc)
    precondition(A.classify(errSecCSGuestInvalid) == .invalid)
    precondition(A.classify(errSecCSStaticCodeChanged) == .invalid)
    precondition(A.classify(errSecCSSignatureFailed) == .invalid)
    precondition(A.classify(errSecCSUnsigned) == .unsigned)
    precondition(A.classify(errSecCSNoSuchCode) == .unavailable)
    precondition(A.classify(errSecCSSignatureNotVerifiable) == .unavailable)

    let identify: (pid_t) -> A.ProcessID? = {
        A.ProcessID(pid: $0, started: 1, name: "Fixture\n\u{202E}!!!!!!")
    }
    func evaluate(_ findings: [A.Finding]) -> GuardCheck {
        A.evaluate(findings.indices.map { pid_t($0 + 1) }, identify: identify,
                   check: { findings[Int($0) - 1] }, expired: { false })
    }
    precondition(evaluate([]).level == .unknown)
    let passed = evaluate([.valid, .valid])
    precondition(passed.level == .pass && passed.value == "2 valid" && !passed.detail.contains("Fixture"))
    precondition(evaluate([.adHoc, .valid]).level == .info)
    precondition(evaluate([.adHoc, .unavailable]).level == .unknown)
    let mixed = evaluate([.invalid, .unsigned, .unavailable, .valid])
    precondition(mixed.level == .review && mixed.value == "2 to review" && mixed.action == .applications)
    precondition(mixed.detail.contains("1 could not be checked") && mixed.detail.contains("Fixture (PID 1)"))
    precondition(!mixed.detail.contains("\u{202E}") && !mixed.detail.contains("!"))
    precondition(evaluate(Array(repeating: .invalid, count: 8)).detail.components(separatedBy:"signature check failed").count == 9)
    precondition(evaluate(Array(repeating: .valid, count: 65)).level == .unknown)

    var started: UInt64 = 1
    let reused = A.evaluate([42], identify: { A.ProcessID(pid: $0, started: started, name: "Fixture") },
                            check: { _ in started += 1; return .invalid }, expired: { false })
    precondition(reused.level == .unknown && !reused.detail.contains("Fixture"))
    let skipped = A.evaluate([42], identify: identify, check: { _ in fatalError() }, expired: { true })
    precondition(skipped.level == .unknown)
    let hidden = A.evaluate([42], identify: { _ in nil }, check: { _ in fatalError() }, expired: { false })
    precondition(hidden.level == .unknown)
}
