import Foundation

/// Polls the pasteboard's `changeCount` and feeds each new copy through the pipeline.
/// Not thread-safe: call `poll` from one serial queue only.
public final class ClipboardPoller: @unchecked Sendable {
    private let pasteboard: any PasteboardReading
    private let source: any SourceAppProviding
    private let pipeline: CapturePipeline
    private let onError: @Sendable (Error) -> Void
    private var lastChangeCount: Int
    private var lastPollAt: Date
    private var lastPauseGeneration: Int

    /// The pasteboard content present at start is the baseline and is not captured.
    public init(
        pasteboard: any PasteboardReading, source: any SourceAppProviding,
        pipeline: CapturePipeline,
        now: Date = Date(), onError: @escaping @Sendable (Error) -> Void = { _ in }
    ) {
        self.pasteboard = pasteboard
        self.source = source
        self.pipeline = pipeline
        self.onError = onError
        lastChangeCount = pasteboard.changeCount
        lastPollAt = now
        lastPauseGeneration = pipeline.control.pauseGeneration
    }

    /// Returns the outcome when the pasteboard changed since the last call, nil otherwise (also
    /// when the pasteboard changed while being read; the next call handles it). A failing store
    /// reports through `onError` and drops that copy; polling continues.
    ///
    /// Without `now` the clock is read after each access to the pasteboard. An access can wait for
    /// the main thread, and an app that came to the front meanwhile may have made the copy.
    @discardableResult
    public func poll(now: Date? = nil) -> CaptureOutcome? {
        let windowStart = lastPollAt
        let control = pipeline.control
        let generation = control.pauseGeneration
        guard pasteboard.changeCount != lastChangeCount else {
            lastPollAt = now ?? Date()
            lastPauseGeneration = generation
            return nil
        }
        // While paused, and after a pause that ended between two polls, the pasteboard is not
        // read and the change is forgotten for good.
        if control.isPaused || generation != lastPauseGeneration {
            lastPauseGeneration = generation
            lastChangeCount = pasteboard.changeCount
            lastPollAt = now ?? Date()
            return .skipped(.paused)
        }
        // A snapshot that failed keeps the window open, so the retry still covers the apps that
        // were frontmost since the last processed poll.
        guard let snapshot = pasteboard.snapshot() else { return nil }
        let readAt = now ?? Date()
        lastPollAt = readAt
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
