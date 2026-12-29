import Foundation

/// The policy that device management installed on this Mac, or why it does not count.
public enum ManagedSafePastePolicy: Sendable, Equatable {
    public enum Problem: Error, Sendable, Equatable {
        /// The file exists but cannot be opened or read.
        case unreadable
        /// Somebody other than an administrator could have written it.
        case notProtected
        /// The text of `SafePastePolicyError`: the field and what is wrong with it.
        case invalid(String)
    }

    case absent
    case valid(SafePastePolicy, warnings: [String])
    /// `SafePastePolicy.strict` applies.
    case broken(Problem)

    public static let standardFile = URL(
        fileURLWithPath: "/Library/Application Support/\(AppInfo.name)/safe-paste-policy.json")

    /// What applies; nil without a policy.
    public var policy: SafePastePolicy? {
        switch self {
        case .absent: nil
        case .valid(let policy, _): policy
        case .broken: .strict
        }
    }

    public var warnings: [String] {
        if case .valid(_, let warnings) = self { return warnings }
        return []
    }

    public var problem: Problem? {
        if case .broken(let problem) = self { return problem }
        return nil
    }

    /// Reads the file. It counts only if it belongs to `owner`, by default root, and nobody else
    /// can write to it. Everything is asked of the open file, so it cannot be swapped in between.
    public static func load(from file: URL = standardFile, owner: UInt32 = 0) -> Self {
        // Not blocking, in case somebody put a pipe there.
        let descriptor = open(file.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT, ENOTDIR: return .absent
            case ELOOP: return .broken(.notProtected)
            default: return .broken(.unreadable)
            }
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { return .broken(.unreadable) }
        guard status.st_mode & S_IFMT == S_IFREG, status.st_uid == owner,
            status.st_mode & (S_IWGRP | S_IWOTH) == 0
        else { return .broken(.notProtected) }
        do {
            let limit = SafePastePolicy.maximumBytes + 1
            let data = try handle.read(upToCount: limit) ?? Data()
            let read = try SafePastePolicy.read(data)
            return .valid(read.policy, warnings: read.warnings)
        } catch let error as SafePastePolicyError {
            return .broken(.invalid(error.message))
        } catch {
            return .broken(.unreadable)
        }
    }

    /// Changes whenever the file does, without reading it; nil without a file.
    public static func stamp(of file: URL = standardFile) -> String? {
        var status = stat()
        guard lstat(file.path, &status) == 0 else { return errno == ENOENT ? nil : "\(errno)" }
        #if canImport(Darwin)
            let time = status.st_mtimespec
        #else
            let time = status.st_mtim
        #endif
        return [
            "\(status.st_ino)", "\(status.st_size)", "\(status.st_uid)", "\(status.st_mode)",
            "\(time.tv_sec).\(time.tv_nsec)",
        ].joined(separator: "-")
    }
}
