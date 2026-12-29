import Foundation

/// Writes files and folders only the user can read, from the first moment on and also in a shared
/// folder. They are built in a temporary folder of the user on the same volume, which has no access
/// list (ACL) they could inherit, and are moved to the target once complete. A failed write leaves
/// nothing behind.
enum PrivateFiles {
    /// Writes `data` to `target`, replacing a file that is already there.
    static func write(_ data: Data, to target: URL) throws {
        try build(target) { try create(data, at: $0) }
    }

    /// Writes `data` into `directory` under the first of `names` that is free. Never replaces what
    /// is already there.
    static func write(
        _ data: Data, to directory: URL, underFirstFreeOf names: some Sequence<String>
    ) throws -> URL {
        try withStagingFolder(for: directory.appendingPathComponent("export")) { staging in
            let file = staging.appendingPathComponent("export")
            try create(data, at: file)
            for name in names {
                let target = directory.appendingPathComponent(name)
                if try moveWithoutReplacing(file, to: target) { return target }
            }
            throw POSIXError(.EEXIST)
        }
    }

    /// Creates a folder at `target` with what `fill` puts into the folder it is given.
    static func writeFolder(to target: URL, fill: (URL) throws -> Void) throws {
        try build(target) { folder in
            guard mkdir(folder.path, 0o700) == 0 else { throw lastError() }
            try fill(folder)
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

    /// For a volume that cannot move a file without replacing another: takes the name with an empty
    /// file first and replaces that one. False if the name is taken.
    static func moveReservingName(_ source: URL, to target: URL) throws -> Bool {
        do {
            try create(Data(), at: target)
        } catch let error as POSIXError where error.code == .EEXIST {
            return false
        }
        guard rename(source.path, target.path) == 0 else {
            let error = lastError()
            unlink(target.path)
            throw error
        }
        return true
    }

    /// False if there is already something at `target`.
    private static func moveWithoutReplacing(_ source: URL, to target: URL) throws -> Bool {
        if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 { return true }
        let error = lastError()
        switch error.code {
        case .EEXIST: return false
        case .ENOTSUP, .EOPNOTSUPP: return try moveReservingName(source, to: target)
        default: throw error
        }
    }

    private static func build(_ target: URL, _ make: (URL) throws -> Void) throws {
        try withStagingFolder(for: target) { staging in
            let item = staging.appendingPathComponent(target.lastPathComponent)
            try make(item)
            guard rename(item.path, target.path) == 0 else { throw lastError() }
        }
    }

    private static func withStagingFolder<Result>(
        for target: URL, _ body: (URL) throws -> Result
    ) throws -> Result {
        // Not next to the target: whoever may write there could swap the folder in between.
        let staging = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target,
            create: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try removeAccessList(fromFolder: staging)
        return try body(staging)
    }

    /// Drops the access list, whose entries would grant others access in spite of the mode. The
    /// folder is still empty then.
    private static func removeAccessList(fromFolder folder: URL) throws {
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw lastError() }
        defer { close(descriptor) }
        // Usually there is none, and some volumes, such as network shares, refuse to set one.
        guard let inherited = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) else { return }
        acl_free(UnsafeMutableRawPointer(inherited))
        guard let empty = acl_init(1) else { throw lastError() }
        defer { acl_free(UnsafeMutableRawPointer(empty)) }
        guard acl_set_fd_np(descriptor, empty, ACL_TYPE_EXTENDED) == 0 else { throw lastError() }
    }

    private static func lastError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
