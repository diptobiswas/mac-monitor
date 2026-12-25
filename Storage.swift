import Foundation
import Darwin
import DiskArbitration
import IOKit

struct Storage: Codable {
    var name = "Startup disk"
    var total: UInt64?
    var free: UInt64?
    var important: UInt64?
    var devices: [DeviceReading] = []
}

struct DeviceReading: Codable {
    var name: String
    var kind: String
    var total: UInt64?
    var free: UInt64?
    var charge: Int?
    var url: URL?
}

/// Owned by the sampling queue. Never enumerate files to populate a tile.
final class StorageReader {
    private var cached = Storage()
    private var sampled: TimeInterval = -.infinity
    private var peripherals: TimeInterval = -.infinity
    private var estimate: TimeInterval = -.infinity
    private let data = URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true)

    func invalidate() { sampled = -.infinity; peripherals = -.infinity; estimate = -.infinity }

    func read(detail: String?, includeDevices: Bool = true) -> Storage {
        let now = ProcessInfo.processInfo.systemUptime
        // statfs reads the actual filesystem. Asking about reclaimable space also
        // wakes CacheDelete providers, so only do that when the user inspects Disk.
        if now - sampled >= (detail == nil ? 30 : 5) {
            var volume = statfs()
            if statfs(data.path, &volume) == 0 {
                cached.total = Self.capacity(volume.f_blocks, blockSize: volume.f_bsize)
                cached.free = Self.capacity(volume.f_bavail, blockSize: volume.f_bsize)
            } else { cached.total = nil; cached.free = nil }
            sampled = now
        }
        if includeDevices, let detail { refreshDetails(detail) }
        return cached
    }

    func applyDetails(_ detail:String, to value:inout Storage) {
        refreshDetails(detail)
        value.devices=cached.devices
        value.name=cached.name
        value.important=cached.important
    }

    private func refreshDetails(_ detail:String) {
        let now = ProcessInfo.processInfo.systemUptime
        if now - peripherals >= 15 {
            let volumes = mountedVolumes()
            cached.name = volumes.startup
            cached.devices = volumes.external + accessories()
            peripherals = now
        }
        if detail == "disk" && now - estimate >= 60 {
            let url = URL(fileURLWithPath: data.path)
            let important = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            cached.important = important?.volumeAvailableCapacityForImportantUsage.flatMap { UInt64(exactly:$0) }
            estimate = now
        }
    }

    static func capacity(_ blocks: UInt64, blockSize: UInt32) -> UInt64? {
        let (bytes, overflow) = blocks.multipliedReportingOverflow(by: UInt64(blockSize))
        return overflow || blockSize == 0 ? nil : bytes
    }

    private func mountedVolumes() -> (startup: String, external: [DeviceReading]) {
        let session = DASessionCreate(nil)
        func description(_ url: URL) -> [String: Any]? {
            guard let session, let disk = DADiskCreateFromVolumePath(nil, session, url as CFURL) else { return nil }
            return DADiskCopyDescription(disk) as? [String: Any]
        }
        func name(_ url: URL, _ info: [String: Any]?) -> String? {
            if let label = info?[kDADiskDescriptionVolumeNameKey as String] as? String, !label.isEmpty {
                return label
            }
            return try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName
        }
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let startup = name(root, description(root)) ?? "Startup disk"
        guard session != nil else { return (startup, []) }
        func reading(_ url: URL, expected: fsid_t?) -> DeviceReading? {
            guard let info = description(url),
                  info[kDADiskDescriptionDeviceInternalKey as String] as? Bool == false,
                  let transport = info[kDADiskDescriptionDeviceProtocolKey as String] as? String,
                  !["Virtual Interface", "Disk Image", "File"].contains(transport) else { return nil }
            // Refresh capacity only for physical external drives. An unmount
            // between enumeration and statfs must not show the parent disk's size.
            var fs = statfs()
            guard statfs(url.path, &fs) == 0, fs.f_flags & UInt32(MNT_LOCAL) != 0 else { return nil }
            if let expected, expected.val != fs.f_fsid.val { return nil }
            return DeviceReading(name: name(url, info) ?? url.lastPathComponent, kind: transport,
                                 total: Self.capacity(fs.f_blocks, blockSize: fs.f_bsize),
                                 free: Self.capacity(fs.f_bavail, blockSize: fs.f_bsize), url: url)
        }
        // Fetch only the mount table here. A blocking refresh across every mount
        // could make one disconnected network volume stall all the live meters.
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&mounts, MNT_NOWAIT)
        var drives: [DeviceReading]
        if count > 0, let mounts {
            defer { free(mounts) }
            drives = UnsafeBufferPointer(start: mounts, count: Int(count)).compactMap { fs in
                let mask = UInt32(MNT_LOCAL | MNT_DONTBROWSE | MNT_ROOTFS)
                guard fs.f_flags & mask == UInt32(MNT_LOCAL) else { return nil }
                let url = withUnsafeBytes(of: fs.f_mntonname) {
                    URL(fileURLWithFileSystemRepresentation: $0.baseAddress!.assumingMemoryBound(to: CChar.self),
                        isDirectory: true, relativeTo: nil)
                }
                return reading(url, expected: fs.f_fsid)
            }
        } else {
            let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [],
                                                            options: .skipHiddenVolumes) ?? []
            drives = urls.compactMap { reading($0, expected: nil) }
        }
        return (startup, drives.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
    }

    // Best effort only. No Bluetooth discovery or IOHIDManager event access.
    private func accessories() -> [DeviceReading] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
              IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [DeviceReading] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue()
            }
            guard let percent = property("BatteryPercent") as? Int, (0...100).contains(percent),
                  let name = property("Product") as? String, !name.isEmpty,
                  let kind = property("Transport") as? String,
                  kind.hasPrefix("Bluetooth") || kind == "USB" else { continue }
            result.append(.init(name: name, kind: kind, charge: percent))
        }
        return result.sorted { ($0.charge ?? 101) < ($1.charge ?? 101) }
    }
}

struct Analysis {
    let categories: [(String, UInt64)]
    let incomplete: Bool
    let date: Date
    let files: Int
}

/// Main-thread API. Invalidate completions even if the worker already finished.
final class FolderScan {
    private let queue = DispatchQueue(label: "MacMonitor.folderScan", qos: .utility)
    private var active: Progress?

    func start(roots: [URL], completion: @escaping (Analysis) -> Void) {
        cancel()
        let ticket = Progress(totalUnitCount: -1)
        active = ticket
        queue.async { [weak self] in
            guard !ticket.isCancelled else { return }
            let result = FolderInventory(ticket).scan(roots)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active === ticket, !ticket.isCancelled else { return }
                self.active = nil
                completion(result)
            }
        }
    }

    func cancel() {
        active?.cancel()
        active = nil
    }

    deinit { active?.cancel() }
}

// Operate on directory descriptors, never opening regular files. Count allocated
// blocks, not logical length. Shared APFS clone extents can still overlap.
private final class FolderInventory {
    private enum Category: String, CaseIterable {
        case documents = "Documents", applications = "Applications", desktop = "Desktop"
        case downloads = "Downloads", trash = "Trash", other = "Other"

        static func folder(_ name: String, inside parent: Category?) -> Category? {
            if let parent { return parent }
            switch name {
            case "Desktop": return .desktop
            case "Downloads": return .downloads
            case ".Trash", ".Trashes": return .trash
            default: return name.lowercased().hasSuffix(".app") ? .applications : nil
            }
        }

        static let documentTypes: Set<Substring> = [
            "pdf", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "pages", "numbers", "key",
            "rtf", "txt", "md", "html", "csv", "json", "swift", "c", "cpp", "h", "js", "ts",
            "py", "rb", "php", "yaml", "yml", "plist", "vcf", "vcard", "odt"
        ]
    }

    private struct FileID: Hashable {
        let device: dev_t
        let inode: ino_t
        init(_ info: stat) { device = info.st_dev; inode = info.st_ino }
    }

    private let ticket: Progress
    private var seen = Set<FileID>()
    private var sizes: [Category: UInt64] = [:]
    private var partial = false
    private var files = 0
    private var remaining = 1_000_000

    init(_ ticket: Progress) { self.ticket = ticket }

    func scan(_ roots: [URL]) -> Analysis {
        func result() -> Analysis {
            Analysis(categories: Category.allCases.compactMap { category in
                sizes[category].map { (category.rawValue, $0) }
            }, incomplete: partial, date: Date(), files: files)
        }
        // Disable cloud materialization only on this worker thread. Fail closed.
        let policy = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
        guard previous >= 0,
              setiopolicy_np(policy, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
            partial = true
            return result()
        }
        defer { _ = setiopolicy_np(policy, IOPOL_SCOPE_THREAD, previous) }
        if roots.isEmpty || roots.count > 128 { partial = true }
        for root in roots.prefix(128).sorted(by: { $0.path.count < $1.path.count }) {
            guard remaining > 0, !ticket.isCancelled else { break }
            guard root.isFileURL else { partial = true; continue }
            var info = stat()
            let path = root.path
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  info.st_flags & UInt32(SF_DATALESS) == 0 else { partial = true; continue }
            let group = root.pathComponents.reduce(nil as Category?) { Category.folder($1, inside: $0) }
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            walk(fd, expected: info, group: group)
        }
        return result()
    }

    // Keep directory depth off the worker thread's limited call stack.
    private struct Frame {
        let fd: Int32
        let dir: UnsafeMutablePointer<DIR>
        let group: Category?
    }

    private func frame(_ fd: Int32, expected: stat, group: Category?, root: Bool = false) -> Frame? {
        guard fd >= 0 else { partial = true; return nil }
        var info = stat()
        var volume = statfs()
        guard fstat(fd, &info) == 0, FileID(info) == FileID(expected),
              !root || (fstatfs(fd, &volume) == 0 && volume.f_flags & UInt32(MNT_LOCAL) != 0),
              let dir = fdopendir(fd) else {
            close(fd)
            partial = true
            return nil
        }
        guard remember(info) else { closedir(dir); return nil }
        return Frame(fd: fd, dir: dir, group: group)
    }

    private func walk(_ fd: Int32, expected: stat, group: Category?) {
        guard let first = frame(fd, expected: expected, group: group, root: true) else { return }
        var stack = [first]
        defer { for item in stack { closedir(item.dir) } }
        while let current = stack.last {
            guard remaining > 0, !ticket.isCancelled else { partial = true; return }
            errno = 0
            guard let entry = readdir(current.dir) else {
                if errno != 0 { partial = true }
                closedir(stack.removeLast().dir)
                continue
            }
            remaining -= 1
            let length = Int(entry.pointee.d_namlen)
            withUnsafePointer(to: &entry.pointee.d_name) { tuple in
                tuple.withMemoryRebound(to: CChar.self, capacity: length + 1) { name in
                    guard strcmp(name, ".") != 0, strcmp(name, "..") != 0 else { return }
                    var item = stat()
                    guard fstatat(current.fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0,
                          item.st_dev == expected.st_dev, item.st_flags & UInt32(SF_DATALESS) == 0
                    else { partial = true; return }
                    switch item.st_mode & S_IFMT {
                    case S_IFDIR:
                        guard stack.count < 64 else { partial = true; return }
                        let child = openat(current.fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                        let category = Category.folder(String(cString: name), inside: current.group)
                        if let next = frame(child, expected: item, group: category) { stack.append(next) }
                    case S_IFREG:
                        guard item.st_nlink <= 1 || remember(item) else { return }
                        let category: Category
                        if let group = current.group { category = group }
                        else if let dot = strrchr(name, 46),
                                Category.documentTypes.contains(Substring(String(cString: dot + 1).lowercased())) {
                            category = .documents
                        } else { category = .other }
                        let bytes = UInt64(max(0, item.st_blocks)) * 512
                        sizes[category, default: 0] += bytes
                        files += 1
                    default: break // Ignore symbolic links, sockets and special files.
                    }
                }
            }
        }
    }

    private func remember(_ info: stat) -> Bool {
        guard seen.count < 100_000 else { partial = true; remaining = 0; return false }
        return seen.insert(FileID(info)).inserted
    }
}
