import Foundation

@testable import ClipKnotCore

/// Made-up values in the form of real ones. They are put together here, so that no scanner of this
/// repository takes them for a leak.
enum SafePasteFixture {
    static let token = "ghp_" + "Zx81kQpL0vRt6YwBn3MsHd7JcFa5Ue2TgXo9"
    static let key = "AKIA" + "Q3EGR7MZL5TWXKP2"
    static let password = "tR4!vQ9z-Lm27pXs"
    static let config = "host = db.example.com\npassword = \"" + password + "\"\n"
}

/// Time that only moves when a test says so.
final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval = 1_000
    var time: TimeInterval { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
}

/// A pasteboard in memory, for tests that take hundreds of steps within milliseconds. Under so many
/// calls the pasteboard server of macOS 15 was seen to leave one without an answer: it was idle, and
/// the test waited for ever.
final class MemoryBoard: SafePasteBoard, @unchecked Sendable {
    private let lock = NSLock()
    private var clip = SafePasteClip()
    private var count = 1

    var changeCount: Int { lock.withLock { count } }

    func read(at changeCount: Int) -> SafePasteReading {
        lock.withLock { changeCount == count ? .content(clip) : .changed }
    }

    func write(_ clip: SafePasteClip) -> Int {
        lock.withLock {
            self.clip = SafePasteClip(items: clip.items.filter { !$0.flavours.isEmpty })
            count += 1
            return count
        }
    }

    /// The two steps of a copy, for a look in between.
    func empty() { _ = write(SafePasteClip()) }
    func fill(_ text: String) { lock.withLock { clip = SafePasteClip(text: text) } }
}

extension TestBoard: UserPasteboard {}
extension MemoryBoard: UserPasteboard {
    var board: MemoryBoard { self }
}

/// What a test does with a pasteboard in the place of the user.
protocol UserPasteboard {
    associatedtype Board: SafePasteBoard
    var board: Board { get }
}

extension UserPasteboard {
    /// What a copy in another app does.
    func copy(_ clip: SafePasteClip) { _ = board.write(clip) }
    func copy(_ text: String) { copy(SafePasteClip(text: text)) }

    var contents: SafePasteClip {
        guard case .content(let clip) = board.read(at: board.changeCount) else { return .init() }
        return clip
    }

    /// Without what ClipKnot adds.
    var userContents: SafePasteClip {
        SafePasteClip(
            items: contents.items.map { item in
                .init(flavours: item.flavours.filter { $0.type != OwnCopyWriter.markerType })
            })
    }

    var text: String? { contents.items.first?.text }
    var types: Set<String> { Set(contents.items.flatMap { $0.flavours.map(\.type) }) }

    /// Everything on the pasteboard as bytes, to look for what must not be there.
    func holds(_ secret: String) -> Bool {
        contents.items.contains { item in
            item.flavours.contains { flavour in
                [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian].contains {
                    secret.data(using: $0).flatMap { flavour.data.range(of: $0) } != nil
                }
            }
        }
    }
}

extension SafePasteTargetRule {
    static let terminal = SafePasteTargetRule(
        kind: "terminal", protectsClips: true, protectsAnswers: false, isAIChat: false)
    static let editor = SafePasteTargetRule(
        kind: "editor", protectsClips: true, protectsAnswers: false, isAIChat: false)
}

extension SafePasteClip {
    static func item(_ flavours: [(String, String)]) -> Item {
        Item(flavours: flavours.map { Flavour(type: $0.0, data: Data($0.1.utf8)) })
    }
    static func rich(_ flavours: [(String, String)]) -> SafePasteClip {
        SafePasteClip(items: [item(flavours)])
    }
}
