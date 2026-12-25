import Foundation
import Darwin

func testStorage() {
    precondition(Thread.isMainThread)
    precondition(StorageReader.capacity(0, blockSize: 4096) == 0)
    precondition(StorageReader.capacity(1_000_000_000, blockSize: 4096) == 4_096_000_000_000)
    precondition(StorageReader.capacity(10, blockSize: 0) == nil)
    precondition(StorageReader.capacity(.max, blockSize: 512) == nil)
    let volumes = StorageReader()
    let idle = volumes.read(detail: nil)
    precondition(idle.devices.isEmpty && idle.total != nil)
    let mounted = volumes.read(detail: "overview")
    precondition(!mounted.name.isEmpty)
    for device in mounted.devices where device.url != nil {
        precondition(device.url?.isFileURL == true && !device.name.isEmpty)
        precondition(!["Virtual Interface", "Disk Image", "File"].contains(device.kind))
    }
    let fm = FileManager.default
    // Darwin O_NOFOLLOW_ANY rejects /var's intermediate symlink.
    let path = realpath(fm.temporaryDirectory.path, nil)!
    defer { free(path) }
    let base = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        .appendingPathComponent("MacMonitorTests-\(UUID().uuidString)", isDirectory: true)
    let root = base.appendingPathComponent("Fixture", isDirectory: true)
    func fixture(_ path: String) -> UInt64 {
        let file = root.appendingPathComponent(path)
        try! fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(repeating: 42, count: 8123).write(to: file)
        var info = stat()
        precondition(lstat(file.path, &info) == 0)
        return UInt64(info.st_blocks) * 512
    }
    let expected = [
        "Desktop": fixture("Desktop/notes.md"),
        "Applications": fixture("Demo.app/Contents/example.txt"),
        "Downloads": fixture("Downloads/Example.app/binary"),
        "Documents": fixture("Work/Example.PDF"),
        "Trash": fixture(".Trash/notes.txt"),
        "Other": fixture("Work/blob.xyz")
    ]
    try! fm.linkItem(at: root.appendingPathComponent("Work/blob.xyz"),
                     to: root.appendingPathComponent("copy.xyz"))
    try! fm.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
    try! Data(repeating: 8, count: 16384).write(to: base.appendingPathComponent("ignored"))
    try! fm.createSymbolicLink(at: root.appendingPathComponent("outside"),
                               withDestinationURL: base.appendingPathComponent("ignored"))

    let scanner = FolderScan()
    func read(_ roots: [URL]) -> Analysis {
        var result: Analysis?
        scanner.start(roots: roots) { value in
            precondition(Thread.isMainThread)
            result = value
        }
        let deadline = Date().addingTimeInterval(5)
        while result == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        guard let result else { fatalError("Storage completion timed out") }
        return result
    }
    scanner.start(roots: [root]) { _ in fatalError("Unexpected cancelled completion") }
    scanner.cancel()
    scanner.start(roots: [root]) { _ in fatalError("Unexpected superseded completion") }
    let result = read([root.appendingPathComponent("Work"), root, root])
    precondition(!result.incomplete && result.files == 6)
    precondition(Dictionary(uniqueKeysWithValues: result.categories) == expected)
    let skipped = read([root.appendingPathComponent("loop"), root.appendingPathComponent("missing")])
    precondition(skipped.incomplete && skipped.files == 0 && skipped.categories.isEmpty)
    let nested = read([root.appendingPathComponent("Downloads/Example.app")])
    precondition(!nested.incomplete && nested.files == 1 && nested.categories.first?.0 == "Downloads")

    let deep = base.appendingPathComponent("Deep", isDirectory: true)
    let leaf = (0..<65).reduce(deep) { url, _ in url.appendingPathComponent("d", isDirectory: true) }
    try! fm.createDirectory(at: leaf, withIntermediateDirectories: true)
    precondition(read([deep]).incomplete)
}
