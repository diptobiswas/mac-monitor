import Darwin
import Foundation

func testStartupChecks() {
    let fm = FileManager.default
    let tmp = realpath(fm.temporaryDirectory.path, nil)!
    defer { free(tmp) }
    let base = URL(fileURLWithPath: String(cString: tmp), isDirectory: true)
        .appendingPathComponent("StartupTests-\(UUID())", isDirectory: true)
    defer { try? fm.removeItem(at: base) }
    let user = base.appendingPathComponent("user", isDirectory: true)
    let system = base.appendingPathComponent("system", isDirectory: true)
    let folders: [StartupChecks.Folder] = [(user.path, getuid()), (system.path, getuid())]
    func scan(_ previous: [String: String]? = nil) -> StartupChecks.Result {
        StartupChecks.run(previous: previous, folders: folders)
    }

    // Missing per-user launch folders are normal. Only read and write fixtures.
    precondition(scan().inventory == [:])
    try! fm.createDirectory(at: user, withIntermediateDirectories: true)
    try! fm.createDirectory(at: system, withIntermediateDirectories: true)
    let original = user.appendingPathComponent("example.plist")
    let second = system.appendingPathComponent("example.plist")
    let payload = Data("<plist><dict><key>Label</key><string>private-value</string></dict></plist>".utf8)
    try! payload.write(to: original)
    try! payload.write(to: second)
    precondition(chmod(user.path, 0o700) == 0 && chmod(system.path, 0o700) == 0)
    precondition(chmod(original.path, 0o600) == 0 && chmod(second.path, 0o600) == 0)
    try! payload.write(to: user.appendingPathComponent("unrelated.txt"))
    let first = scan()
    precondition(first.checks.map(\.level) == [.info, .pass])
    let old = first.inventory!
    precondition(old.count == 2 && old.allSatisfy {
        Data(base64Encoded: $0.key)?.count == 32 && Data(base64Encoded: $0.value)?.count == 32
    })
    precondition(scan(old).checks.map(\.level) == [.pass, .pass])
    try! Data(payload.reversed()).write(to: original) // Same size, changed bytes.
    let changed = scan(old)
    precondition(changed.checks[0].level == .review && changed.inventory != old)
    precondition(changed.checks[0].detail.contains("example.plist"))
    precondition(scan(old).checks[0].level == .review)
    precondition(scan(changed.inventory).checks[0].level == .pass)

    precondition(chmod(original.path, 0o664) == 0)
    let shared = scan(changed.inventory)
    precondition(shared.checks.map(\.level) == [.review, .review])
    precondition(scan(shared.inventory).checks.map(\.level) == [.pass, .review])
    precondition(chmod(original.path, 0o600) == 0)
    precondition(chmod(user.path, 0o777) == 0)
    precondition(scan().checks[1].level == .review)
    precondition(chmod(user.path, 0o700) == 0)
    let wrongOwner = StartupChecks.run(previous: nil, folders: [(user.path, getuid() + 1)])
    precondition(wrongOwner.checks[1].level == .review)

    let baseline = scan().inventory!
    let added = user.appendingPathComponent("unsafe\n\u{202e}" + String(repeating: "x", count: 100) + ".PLIST")
    try! payload.write(to: added)
    let additions = scan(baseline)
    let detail = additions.checks[0].detail
    precondition(additions.checks[0].level == .review && detail.contains("unsafe"))
    precondition(!detail.contains("\n") && !detail.contains("\u{202e}") && !detail.contains(base.path))
    precondition(!detail.contains("private-value") && detail.count < 220)
    try! fm.moveItem(at: added, to: base.appendingPathComponent("removed"))
    let deletion = scan(additions.inventory)
    precondition(deletion.checks[0].level == .review && deletion.checks[0].detail.contains("1 removed"))

    let batch = base.appendingPathComponent("bulk")
    try! fm.createDirectory(at: batch, withIntermediateDirectories: false)
    for i in 1...11 { try! payload.write(to:batch.appendingPathComponent("item-\(i).plist")) }
    let oversized = StartupChecks.run(previous:[:], folders:[(batch.path,getuid())])
    precondition(oversized.checks.first?.level == .review && oversized.inventory?.count == 11 && oversized.checks[0].detail.contains("item-10.plist"))
    let obstacle = user.appendingPathComponent("obstacle.plist")
    try! fm.createSymbolicLink(at: obstacle, withDestinationURL: original)
    precondition(scan(baseline).inventory == nil && scan(baseline).checks.map(\.level) == [.unknown, .review])
    precondition(scan([:]).inventory == nil && scan([:]).checks[0].level == .review)
    try! fm.moveItem(at: obstacle, to: base.appendingPathComponent("link"))
    try! Data(repeating: 0, count: 256 * 1024 + 1).write(to: obstacle)
    precondition(scan().inventory == nil)
    try! Data().write(to: obstacle)
    precondition(scan().inventory == nil)
    try! fm.moveItem(at: obstacle, to: base.appendingPathComponent("empty"))
    precondition(mkfifo(obstacle.path, 0o600) == 0)
    precondition(scan().inventory == nil)
    let alias = base.appendingPathComponent("alias")
    try! fm.createSymbolicLink(at: alias, withDestinationURL: system)
    precondition(StartupChecks.run(previous: nil, folders: [(alias.path, getuid())]).inventory == nil)

    // Repeat a single isolated fixture instead of creating hundreds of files.
    func repeated(_ count: Int) -> [String: String]? {
        StartupChecks.run(previous: nil, folders: Array(repeating: folders[1], count: count)).inventory
    }
    precondition(repeated(513) == nil)
    try! Data(repeating: 1, count: 256 * 1024).write(to: second)
    precondition(repeated(16)?.count == 16 && repeated(17) == nil)
}
