import Foundation

/// Polls the pasteboard's `changeCount` and feeds each new copy through the pipeline.
/// Not thread-safe: call `poll` from one serial queue only.
public final class ClipboardPoller: @unchecked Sendable {
    private let pasteboard: any PasteboardReading
    private let source: any SourceAppProviding
    private let pipeline: CapturePipeline
    private let onError: @Sendable (Error) -> Void
    private let clock: @Sendable () -> Date
    private var lastChangeCount: Int
    private var lastPollAt: Date
    private var lastPauseGeneration: Int

    /// The pasteboard content present at start is the baseline and is not captured.
    public init(
        pasteboard: any PasteboardReading, source: any SourceAppProviding,
        pipeline: CapturePipeline,
        now: Date = Date(), clock: @escaping @Sendable () -> Date = { Date() },
        onError: @escaping @Sendable (Error) -> Void = { _ in }
    ) {
        self.pasteboard = pasteboard
        self.source = source
        self.pipeline = pipeline
        self.onError = onError
        self.clock = clock
        lastChangeCount = pasteboard.changeCount
        lastPollAt = now
        lastPauseGeneration = pipeline.control.pauseGeneration
    }

    /// Returns the outcome when the pasteboard changed since the last call, nil otherwise (also
    /// when the pasteboard changed while being read; the next call handles it). A failing store
    /// reports through `onError` and drops that copy; polling continues.
    ///
    /// Without `now` the clock is read around each access to the pasteboard, because an access can
    /// wait for the main thread. The window of a copy ends after the access: an app that came to the
    /// front meanwhile may have made it. The next window starts before the access: this thread may
    /// go on late, and a blocked app that was in front in between must not fall into a gap.
    @discardableResult
    public func poll(now: Date? = nil) -> CaptureOutcome? {
        let windowStart = lastPollAt
        let control = pipeline.control
        let generation = control.pauseGeneration
        let lookedAt = now ?? clock()
        guard pasteboard.changeCount != lastChangeCount else {
            lastPollAt = lookedAt
            lastPauseGeneration = generation
            return nil
        }
        // While paused, and after a pause that ended between two polls, the pasteboard is not
        // read and the change is forgotten for good.
        if control.isPaused || generation != lastPauseGeneration {
            lastPauseGeneration = generation
            lastPollAt = now ?? clock()
            lastChangeCount = pasteboard.changeCount
            return .skipped(.paused)
        }
        // A snapshot that failed keeps the window open, so the retry still covers the apps that
        // were frontmost since the last processed poll.
        let nextWindowStart = now ?? clock()
        guard let snapshot = pasteboard.snapshot() else { return nil }
        let readAt = now ?? clock()
        return record(snapshot, from: windowStart, to: readAt, nextWindowStart: nextWindowStart)
    }

    /// Records a copy that was read ahead of the next poll, because the pasteboard is about to
    /// change. A copy that a poll has seen already is not recorded again.
    ///
    /// - Parameter readAt: when the snapshot was read, which is where the window of the copy ends.
    @discardableResult
    public func record(
        ahead snapshot: PasteboardSnapshot, readAt: Date = Date()
    ) -> CaptureOutcome? {
        guard snapshot.changeCount > lastChangeCount else { return nil }
        let control = pipeline.control
        guard !control.isPaused, control.pauseGeneration == lastPauseGeneration else {
            // The next poll forgets the change and notes the pause.
            return .skipped(.paused)
        }
        return record(snapshot, from: lastPollAt, to: readAt, nextWindowStart: readAt)
    }

    private func record(
        _ snapshot: PasteboardSnapshot, from windowStart: Date, to readAt: Date,
        nextWindowStart: Date
    ) -> CaptureOutcome? {
        lastPollAt = nextWindowStart
        lastChangeCount = snapshot.changeCount
        do {
            return try pipeline.process(
                snapshot, sources: source.sources(from: windowStart, to: readAt), at: readAt)
        } catch {
            onError(error)
            return nil
        }
    }
}
