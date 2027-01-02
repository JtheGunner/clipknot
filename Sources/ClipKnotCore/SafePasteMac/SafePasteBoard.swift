import Foundation

/// Everything on a pasteboard at one moment, item by item, each flavour in its original order.
public struct SafePasteClip: Sendable, Equatable {
    public struct Flavour: Sendable, Equatable {
        public let type: String
        public let data: Data

        public init(type: String, data: Data) {
            self.type = type
            self.data = data
        }
    }

    public struct Item: Sendable, Equatable {
        public var flavours: [Flavour]

        public init(flavours: [Flavour]) {
            self.flavours = flavours
        }

        func has(_ type: String) -> Bool { flavours.contains { $0.type == type } }

        /// The plain text of the item; nil when there is none or it is empty.
        var text: String? {
            for type in SafePasteFlavours.plainText {
                guard let flavour = flavours.first(where: { $0.type == type }),
                    let text = SafePasteFlavours.text(of: flavour), !text.isEmpty
                else { continue }
                return text
            }
            return nil
        }

        static func plain(_ text: String) -> Item {
            Item(flavours: [
                Flavour(type: SafePasteFlavours.utf8PlainText, data: Data(text.utf8))
            ])
        }
    }

    public var items: [Item]

    public init(items: [Item] = []) {
        self.items = items
    }

    public init(text: String) {
        items = [.plain(text)]
    }

    var isEmpty: Bool { items.allSatisfy(\.flavours.isEmpty) }

    /// The clip with an empty flavour of each type in every item that lacks it.
    func marked(with types: [String]) -> SafePasteClip {
        SafePasteClip(
            items: items.map { item in
                Item(
                    flavours: item.flavours
                        + types.filter { !item.has($0) }.map { Flavour(type: $0, data: Data()) })
            })
    }
}

/// What reading a pasteboard gave.
public enum SafePasteReading: Sendable, Equatable {
    case content(SafePasteClip)
    /// Something was copied while it was read.
    case changed
    /// A text is announced but does not arrive: its app hangs, or macOS denies the access.
    case unreadable
}

/// The pasteboard as safe paste needs it, replaceable in tests.
public protocol SafePasteBoard: Sendable {
    /// Grows with every write by any app.
    var changeCount: Int { get }
    /// Everything on the pasteboard that belongs to this change count.
    func read(at changeCount: Int) -> SafePasteReading
    /// Replaces the content in one step. Returns the change count that belongs to it.
    func write(_ clip: SafePasteClip) -> Int
}
