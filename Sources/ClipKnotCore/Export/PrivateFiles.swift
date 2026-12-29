import Foundation

/// Writes files and folders only the user can read, from the first moment on and also in a shared
/// folder, whose access list (ACL) they do not take over. They are built under a hidden name next to the target and renamed once complete, so a
/// failed write leaves nothing under the final name.
enum PrivateFiles {
    /// Writes `data` to `target`, replacing a file that is already there.
    static func write(_ data: Data, to target: URL) throws {
        try build(target) { try create(data, at: $0) }
    }

    /// Creates a folder at `target` with what `fill` puts into the folder it is given.
    static func writeFolder(to target: URL, fill: (URL) throws -> Void) throws {
        try build(target) { partial in
            guard mkdir(partial.path, 0o700) == 0 else { throw lastError() }
            let descriptor = open(partial.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard descriptor >= 0 else { throw lastError() }
            defer { close(descriptor) }
            try removeAccessList(from: descriptor)
            try fill(partial)
        }
    }

    /// Creates a new file; fails if there is already something with this name.
    static func create(_ data: Data, at url: URL) throws {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw lastError() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try removeAccessList(from: descriptor)
        try handle.write(contentsOf: data)
        try handle.close()
    }

    private static func build(_ target: URL, _ make: (URL) throws -> Void) throws {
        let partial = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent)-\(UUID().uuidString)")
        do {
            try make(partial)
            guard rename(partial.path, target.path) == 0 else { throw lastError() }
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }

    /// Drops the entries inherited from the parent folder: they would grant others access in spite
    /// of the mode. Called while the file or folder is still empty.
    private static func removeAccessList(from descriptor: Int32) throws {
        guard let empty = acl_init(1) else { throw lastError() }
        defer { acl_free(UnsafeMutableRawPointer(empty)) }
        // A volume without access lists has none to remove.
        guard
            acl_set_fd_np(descriptor, empty, ACL_TYPE_EXTENDED) == 0
                || errno == ENOTSUP || errno == EOPNOTSUPP
        else { throw lastError() }
    }

    private static func lastError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
