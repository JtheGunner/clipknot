import AppKit

/// `NSPasteboard` for safe paste. Reads are bracketed by the change count, as in
/// `SystemPasteboard`. Everything happens on the main thread, see `PasteboardLane`.
public struct SystemSafePasteBoard: SafePasteBoard, @unchecked Sendable {
    private let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int { PasteboardLane.shared.onMain { pasteboard.changeCount } }

    public func read(at changeCount: Int) -> SafePasteReading {
        PasteboardLane.shared.onMain { readNow(at: changeCount) }
    }

    public func write(_ clip: SafePasteClip) -> Int {
        PasteboardLane.shared.onMain { writeNow(clip) }
    }

    private func readNow(at changeCount: Int) -> SafePasteReading {
        guard pasteboard.changeCount == changeCount else { return .changed }
        // Nil means that the pasteboard did not answer; an empty one gives an empty list.
        guard let found = pasteboard.pasteboardItems else {
            return pasteboard.changeCount == changeCount ? .unreadable : .changed
        }
        var items: [SafePasteClip.Item] = []
        for item in found {
            var flavours: [SafePasteClip.Flavour] = []
            for type in item.types {
                if let data = item.data(forType: type) {
                    flavours.append(.init(type: type.rawValue, data: data))
                } else if SafePasteFlavours.isPlainText(type.rawValue) {
                    return pasteboard.changeCount == changeCount ? .unreadable : .changed
                }
            }
            items.append(.init(flavours: flavours))
        }
        guard pasteboard.changeCount == changeCount else { return .changed }
        return .content(SafePasteClip(items: items))
    }

    private func writeNow(_ clip: SafePasteClip) -> Int {
        let count = pasteboard.clearContents()
        let items = clip.items.filter { !$0.flavours.isEmpty }.map { content in
            let item = NSPasteboardItem()
            for flavour in content.flavours {
                item.setData(flavour.data, forType: NSPasteboard.PasteboardType(flavour.type))
            }
            return item
        }
        if !items.isEmpty { pasteboard.writeObjects(items) }
        return count
    }
}
