import CryptoKit
import Darwin
import Foundation

/// Compare the three non-OS launchd configuration directories. Read only
/// bounded, local regular files. Never resolve or execute a job's target.
enum StartupChecks {
    typealias Result = (checks: [GuardCheck], inventory: [String: String]?)
    typealias Folder = (path: String, owner: uid_t)

    static func run(previous: [String: String]?) -> Result {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return run(previous: previous, folders: [
            (home + "/Library/LaunchAgents", getuid()),
            ("/Library/LaunchAgents", 0),
            ("/Library/LaunchDaemons", 0)
        ])
    }

    static func run(previous: [String: String]?, folders: [Folder]) -> Result {
        var scan = Scan(previous: previous)
        for (index, folder) in folders.enumerated() {
            scan.inspect(folder, index: index)
        }
        let count = scan.inventory.count
        let limited = scan.restricted > 0 ? " Metadata only for \(scan.restricted) root-only jobs." : ""
        let changed = scan.changes.count
        let removed = scan.complete ? previous?.keys.filter { scan.inventory[$0] == nil }.count ?? 0 : 0
        var jobs: GuardCheck
        if changed + removed > 0 {
            let names = scan.changes.map(\.title).sorted().joined(separator: ", ")
            let examples = names.isEmpty ? "" : " (\(names))"
            let summary = "\(changed) new or changed\(examples)" + (scan.complete ? ", \(removed) removed." : ". Partial check.")
            jobs = GuardCheck("startup", "Startup jobs", .review, "\(changed + removed) to review",
                              summary + limited + " Verify LaunchAgents and LaunchDaemons against recent installs before accepting.", .loginItems)
            jobs.entries = scan.changes.sorted { $0.title < $1.title }
            if removed > 0 {
                jobs.entries.append(GuardEntry(key:"removed", title:removed == 1 ? "1 startup file removed" : "\(removed) startup files removed",
                    note:"Only fingerprints were saved, so the old names aren’t available."))
            }
        } else if !scan.complete {
            jobs = GuardCheck("startup", "Startup jobs", .unknown, "Incomplete",
                              "A launch folder or job was inaccessible, linked, changing or over the scan limit. Baseline unchanged.", .loginItems)
        } else {
            jobs = GuardCheck("startup", "Startup jobs", previous == nil || scan.restricted > 0 ? .info : .pass,
                              previous == nil ? "\(count) at first check" : "\(count) unchanged",
                              "Compares launch agent and daemon files." + limited + " Review jobs in Login Items. Programs they run are outside this check." +
                              (scan.names.isEmpty ? "" : "\n\n" + scan.names.sorted().joined(separator:"\n")), .loginItems)
        }
        let permissions: GuardCheck
        if scan.unexpected + scan.special > 0 {
            let owner = scan.unexpected > 0 ? "Unexpected owner or shared write access. " : ""
            let linked = scan.special > 0 ? "A link or special file was skipped. " : ""
            permissions = GuardCheck("startup.permissions", "Startup permissions", .review, "\(scan.unexpected + scan.special) to review",
                                     owner + linked + "Review launch files and folders with an administrator.", .loginItems)
        } else {
            permissions = GuardCheck("startup.permissions", "Startup permissions", scan.complete ? .pass : .unknown,
                                     scan.complete ? "As expected" : "Incomplete",
                                     "Checks ownership and Unix write permissions on launch files and their folders. Access control lists are outside this check.", .loginItems)
        }
        return ([jobs, permissions], scan.complete ? scan.inventory : nil)
    }

    private struct Scan {
        let previous: [String: String]?
        var names: [String] = []
        var changes: [GuardEntry] = []
        var inventory = [String: String]()
        var complete = true
        var unexpected = 0
        var special = 0
        var restricted = 0
        var entriesLeft = 512
        var bytesLeft = 4 * 1024 * 1024

        mutating func checkMode(_ item: stat, owner: uid_t) {
            if item.st_uid != owner || item.st_mode & 0o022 != 0 { unexpected += 1 }
        }

        mutating func inspect(_ folder: Folder, index: Int) {
            let fd = open(folder.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW_ANY)
            guard fd >= 0 else {
                if errno == ELOOP { special += 1 }
                if errno != ENOENT { complete = false }
                return
            }
            guard let directory = fdopendir(fd) else { close(fd); complete = false; return }
            defer { closedir(directory) }
            var volume = statfs(), initial = stat()
            guard fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
                  fstat(fd, &initial) == 0 else { complete = false; return }
            checkMode(initial, owner: folder.owner)
            while true {
                errno = 0
                guard let entry = readdir(directory) else {
                    if errno != 0 { complete = false }
                    break
                }
                guard entriesLeft > 0 else { complete = false; return }
                entriesLeft -= 1
                let size = Int(entry.pointee.d_namlen)
                withUnsafePointer(to: &entry.pointee.d_name) { tuple in
                    tuple.withMemoryRebound(to: CChar.self, capacity: size + 1) { name in
                        guard size >= 6, strcasecmp(name + size - 6, ".plist") == 0 else { return }
                        var file = stat()
                        guard fstatat(fd, name, &file, AT_SYMLINK_NOFOLLOW) == 0,
                              file.st_dev == initial.st_dev,
                              file.st_flags & UInt32(SF_DATALESS) == 0 else { complete = false; return }
                        guard file.st_mode & S_IFMT == S_IFREG else { special += 1; complete = false; return }
                        checkMode(file, owner: folder.owner)
                        guard let value = fingerprint(fd, name, file, owner: folder.owner) else { complete = false; return }
                        // Hash raw filename bytes so Unicode variants can't merge.
                        // Only the transient review UI gets a limited display name.
                        var key = SHA256()
                        key.update(data: Data("\(index)/".utf8))
                        key.update(bufferPointer: UnsafeRawBufferPointer(start: name, count: size))
                        let id = Data(key.finalize()).base64EncodedString()
                        inventory[id] = value
                        let category = index == 0 ? "User" : index == 1 ? "Agent" : "Daemon"
                        let description = category + " · " + displayName(name, size)
                        names.append(description)
                        if let previous, previous[id] != value {
                            let kind = previous[id] == nil ? "New" : "Modified"
                            let scope = index == 0 ? "your account" : index == 1 ? "all users" : "system service"
                            let coverage = file.st_uid == 0 && file.st_mode & 0o044 == 0 ? " · May cover metadata only" : ""
                            changes.append(GuardEntry(key:id, title:description, note:"\(kind) · \(scope)" + coverage))
                        }
                    }
                }
            }
            if !unchanged(fd, initial) { complete = false }
        }

        private func displayName(_ name: UnsafePointer<CChar>, _ count: Int) -> String {
            // Exclude markup, control characters and directional overrides.
            let bytes = UnsafeRawBufferPointer(start: name, count: count)
            let safe: [UInt8] = bytes.prefix(42).map { byte in
                switch byte {
                case 45, 46, 48...57, 65...90, 95, 97...122: return byte
                default: return 63
                }
            }
            return String(decoding: safe, as: UTF8.self) + (count > safe.count ? "…" : "")
        }

        private func unchanged(_ fd: Int32, _ expected: stat) -> Bool {
            var current = stat()
            return fstat(fd, &current) == 0 && current.st_ino == expected.st_ino &&
                current.st_dev == expected.st_dev && current.st_size == expected.st_size &&
                current.st_ctimespec.tv_sec == expected.st_ctimespec.tv_sec &&
                current.st_ctimespec.tv_nsec == expected.st_ctimespec.tv_nsec
        }

        private mutating func fingerprint(_ directory: Int32, _ name: UnsafePointer<CChar>, _ file: stat,
                                          owner: uid_t) -> String? {
            guard file.st_size > 0, file.st_size <= min(256 * 1024, bytesLeft) else { return nil }
            let size = Int(file.st_size)
            bytesLeft -= size
            var hash = SHA256()
            hash.update(data: Data("\(file.st_uid):\(file.st_gid):\(file.st_mode):".utf8))
            let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else {
                // Some system-wide launch jobs are deliberately mode 0600.
                // Track replacements and metadata changes without elevation.
                guard errno == EACCES, owner == 0, file.st_uid == 0, file.st_mode & 0o044 == 0 else { return nil }
                restricted += 1
                let stamp = file.st_ctimespec
                hash.update(data: Data("metadata:\(file.st_ino):\(size):\(stamp.tv_sec):\(stamp.tv_nsec)".utf8))
                return Data(hash.finalize()).base64EncodedString()
            }
            defer { close(fd) }
            guard unchanged(fd, file) else { return nil }
            var data = Data(count: size)
            let length = data.withUnsafeMutableBytes { read(fd, $0.baseAddress, size) }
            guard length == size, unchanged(fd, file) else { return nil }
            hash.update(data: Data("content:".utf8))
            hash.update(data: data)
            return Data(hash.finalize()).base64EncodedString()
        }
    }
}
