import Foundation

/// Appends to the log a team switched on. One file per user; every line holds counts and never
/// content, which `SafePasteAudit` checks. Safe to use from any thread.
public final class SafePasteLog: @unchecked Sendable {
    public static let fileName = "safe-paste.jsonl"
    /// More than the longest line there is.
    private static let tailBytes: UInt64 = 64 * 1_024

    private let queue = DispatchQueue(label: "li.wuermli.clipknot.safe-paste-log", qos: .utility)
    private let defaultFolder: URL
    private let onError: @Sendable (Error) -> Void

    public init(defaultFolder: URL, onError: @escaping @Sendable (Error) -> Void = { _ in }) {
        self.defaultFolder = defaultFolder
        self.onError = onError
    }

    /// Where the lines go. A folder that is no absolute path is not guessed at.
    public func file(for policy: SafePastePolicy) -> URL {
        let folder = policy.audit.folder.map { NSString(string: $0).expandingTildeInPath }
        guard let folder, folder.hasPrefix("/") else {
            return defaultFolder.appendingPathComponent(Self.fileName)
        }
        return URL(fileURLWithPath: folder, isDirectory: true)
            .appendingPathComponent(Self.fileName)
    }

    /// Writes the events, in order, soon.
    public func append(
        _ events: [SafePasteAudit.Event], policy: SafePastePolicy, now: Date = Date()
    ) {
        guard policy.isAuditEnabled, !events.isEmpty else { return }
        queue.async { [self] in
            do {
                try write(events, policy: policy, now: now)
            } catch {
                onError(error)
            }
        }
    }

    /// Returns once everything asked for so far is written.
    public func flush() { queue.sync {} }

    private func write(
        _ events: [SafePasteAudit.Event], policy: SafePastePolicy, now: Date
    ) throws {
        let file = file(for: policy)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let descriptor = open(file.path, O_RDWR | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // A line names the one before it, so nobody else may write in between.
        guard flock(descriptor, LOCK_EX) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        defer { flock(descriptor, LOCK_UN) }

        let end = try handle.seekToEnd()
        try handle.seek(toOffset: end - min(end, Self.tailBytes))
        let tail = String(decoding: try handle.readToEnd() ?? Data(), as: UTF8.self)
        var last = tail.split(whereSeparator: \.isNewline).last.map(String.init)
        // A line that a crash cut off stays as it is; the next one starts on its own.
        var text = tail.isEmpty || tail.hasSuffix("\n") ? "" : "\n"
        let audit = SafePasteAudit(policy: policy)
        for event in events {
            guard let line = audit.line(for: event, after: last, now: now) else { continue }
            text += line + "\n"
            last = line
        }
        try handle.write(contentsOf: Data(text.utf8))
    }
}

extension SafePasteEvent {
    /// The entries for the log. A text can hold both restored values and some kept back.
    public var auditEvents: [SafePasteAudit.Event] {
        func entry(_ kind: SafePasteAudit.Kind) -> SafePasteAudit.Event {
            SafePasteAudit.Event(
                kind: kind, target: SafePasteTargetClass(rawValue: target.kind), app: target.app,
                host: target.host, counts: labels, reason: reason)
        }
        guard action == .paste else { return [entry(.originalPasted)] }
        switch status.form {
        case .protected: return [entry(.protected)]
        case .nothing: return [entry(.blocked)]
        case .original, .restored, .restoredWithLinks:
            return (status.restored > 0 ? [entry(.restored)] : [])
                + (status.withheld > 0 ? [entry(.withheld)] : [])
        }
    }
}
