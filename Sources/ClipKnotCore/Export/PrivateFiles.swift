import Foundation

/// Writes files and folders only the user can read, from the first moment on and also in a shared
/// folder. They are built in a hidden folder next to the target that is private and has no access
/// list (ACL), so nothing in it inherits one, and are renamed once complete. A failed write leaves
/// nothing behind.
enum PrivateFiles {
    /// Writes `data` to `target`, replacing a file that is already there.
    static func write(_ data: Data, to target: URL) throws {
        try withStagingFolder(for: target) { staging in
            let file = staging.appendingPathComponent(target.lastPathComponent)
            try create(data, at: file)
            try move(file, to: target)
        }
    }

    /// Creates a folder at `target` with what `fill` puts into the folder it is given.
    static func writeFolder(to target: URL, fill: (URL) throws -> Void) throws {
        try withStagingFolder(for: target) { staging in
            try fill(staging)
            try move(staging, to: target)
        }
    }

    /// Creates a new file in a folder without an access list; fails if there is already something
    /// with this name.
    static func create(_ data: Data, at url: URL) throws {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw lastError() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
    }

    private static func withStagingFolder(
        for target: URL, _ body: (URL) throws -> Void
    ) throws {
        let staging = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent)-\(UUID().uuidString)")
        guard mkdir(staging.path, 0o700) == 0 else { throw lastError() }
        // Does nothing once the folder itself was moved to the target.
        defer { try? FileManager.default.removeItem(at: staging) }
        try removeAccessList(fromFolder: staging)
        try body(staging)
    }

    /// Drops the entries inherited from the parent folder: they would grant others access in spite
    /// of the mode. The folder is still empty then, and whoever opened it before cannot reach the
    /// files created in it afterwards.
    private static func removeAccessList(fromFolder folder: URL) throws {
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw lastError() }
        defer { close(descriptor) }
        guard let empty = acl_init(1) else { throw lastError() }
        defer { acl_free(UnsafeMutableRawPointer(empty)) }
        if acl_set_fd_np(descriptor, empty, ACL_TYPE_EXTENDED) == 0 { return }
        // A volume without access lists has none to remove.
        guard errno == ENOTSUP || errno == EOPNOTSUPP else { throw lastError() }
    }

    private static func move(_ source: URL, to target: URL) throws {
        guard rename(source.path, target.path) == 0 else { throw lastError() }
    }

    private static func lastError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
