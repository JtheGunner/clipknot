import Foundation

/// The versions of a clip: with placeholders for a protected target, with the values put back for
/// an answer. Pure apart from the text recognition of images, which is passed in.
public struct SafePasteForms: Sendable {
    public enum Protection: Sendable, Equatable {
        /// Holds no secret and may leave as it is.
        case clean
        /// What may leave instead. `replaced` counts the placeholders of the text, `leftOut` the
        /// items that hold a secret and no text.
        case changed(SafePasteClip, replaced: Int, leftOut: Int)
        /// Could not be made safe. Nothing may leave.
        case blocked
    }

    public struct Restoration: Sendable, Equatable {
        /// Nil when nothing was put back.
        public var clip: SafePasteClip?
        public var restored = 0
        public var unresolved = 0
        public var withheld = 0
    }

    /// A larger flavour is not read through; it is left out as if it held a secret.
    static let maximumFlavourBytes = 1_000_000

    private let engine: SafePasteEngine
    private let detector: SecretDetector
    private let acceptsMarkup: @Sendable (_ type: String, _ data: Data) -> Bool
    private let markupTexts: @Sendable (_ type: String, _ source: String) -> [String]
    private let imageText: (@Sendable (Data) -> String?)?

    /// - Parameters:
    ///   - detector: the one of the engine.
    ///   - acceptsMarkup: whether HTML or RTF holds no secret and hides no data.
    ///   - markupTexts: what a person reads in it, in several ways.
    ///   - imageText: the text an image shows; nil switches the reading of images off.
    init(
        engine: SafePasteEngine, detector: SecretDetector,
        acceptsMarkup: @escaping @Sendable (String, Data) -> Bool,
        markupTexts: @escaping @Sendable (String, String) -> [String],
        imageText: (@Sendable (Data) -> String?)? = nil
    ) {
        self.engine = engine
        self.detector = detector
        self.acceptsMarkup = acceptsMarkup
        self.markupTexts = markupTexts
        self.imageText = imageText
    }

    // MARK: - Protect

    /// - Parameters:
    ///   - isSecret: the clip is a secret as a whole, whatever its text looks like.
    ///   - isAnswer: an AI chat wrote it, so the hosts it names are not the user's.
    func protect(
        _ clip: SafePasteClip, isSecret: Bool, isAnswer: Bool = false, vault: inout SafePasteVault,
        now: Date
    ) -> Protection {
        var items: [SafePasteClip.Item] = []
        var replaced = 0
        var leftOut = 0
        var isChanged = false
        for item in clip.items {
            guard let text = item.text else {
                if isSecret || carriesSecret(item, text: nil, vault: vault) {
                    leftOut += 1
                    isChanged = true
                } else {
                    items.append(item)
                }
                continue
            }
            if isSecret {
                let placeholder = vault.placeholder(
                    for: text, label: "PASSWORD",
                    avoiding: SafePastePlaceholder.possibleTags(in: text), now: now)
                items.append(.plain(placeholder.text))
                replaced += 1
                isChanged = true
                continue
            }
            let result = engine.protect(
                text, vault: &vault, now: now, trustsHosts: !isAnswer)
            if result.isBlocked { return .blocked }
            if !Self.isSame(result.text, text) {
                items.append(.plain(result.text))
                replaced += result.placeholders.count
                isChanged = true
            } else if carriesSecret(item, text: text, vault: vault) {
                items.append(.plain(text))
                isChanged = true
            } else {
                items.append(item)
            }
        }
        // An app may join the items, which can turn two harmless texts into a name and its value.
        let texts = items.compactMap(\.text)
        if !isSecret, texts.count > 1 {
            let joined = texts.joined(separator: "\n")
            let result = engine.protect(
                joined, vault: &vault, now: now, trustsHosts: !isAnswer)
            if result.isBlocked { return .blocked }
            if !Self.isSame(result.text, joined) {
                items = [.plain(result.text)] + items.filter { $0.text == nil }
                replaced = result.placeholders.count
                isChanged = true
            }
        }
        guard isChanged else { return .clean }
        return .changed(SafePasteClip(items: items), replaced: replaced, leftOut: leftOut)
    }

    /// `String` takes composed and decomposed letters for equal.
    private static func isSame(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    /// Whether any flavour next to the text of an item holds a secret.
    private func carriesSecret(
        _ item: SafePasteClip.Item, text: String?, vault: SafePasteVault
    ) -> Bool {
        item.flavours.contains { flavour in
            if flavour.data.isEmpty || SafePasteFlavours.isOpaque(flavour.type) { return false }
            if SafePasteFlavours.isImage(flavour.type) {
                // Next to a text the image shows that text, as spreadsheets do.
                guard text == nil, let shown = imageText?(flavour.data) else { return false }
                return changesWhenProtected(shown, vault: vault)
            }
            if flavour.data.count > Self.maximumFlavourBytes {
                // A long text was read through as the text of the item.
                return !SafePasteFlavours.isPlainText(flavour.type) || text == nil
            }
            if SafePasteFlavours.isPlainText(flavour.type) {
                guard let other = SafePasteFlavours.text(of: flavour), other != text else {
                    return false
                }
                return changesWhenProtected(other, vault: vault)
            }
            if flavour.type == SafePasteFlavours.html || flavour.type == SafePasteFlavours.rtf {
                return markupCarriesSecret(flavour, vault: vault)
            }
            let content = SafePasteFlavours.readableText(in: flavour.data)
            return showsSecret(content, vault: vault)
                || content.removingPercentEncoding.map { showsSecret($0, vault: vault) } ?? false
        }
    }

    private func markupCarriesSecret(
        _ flavour: SafePasteClip.Flavour, vault: SafePasteVault
    ) -> Bool {
        guard acceptsMarkup(flavour.type, flavour.data),
            let source = String(data: flavour.data, encoding: .utf8)
        else { return true }
        return showsSecret(source, vault: vault)
            || markupTexts(flavour.type, source).contains {
                changesWhenProtected($0, vault: vault)
            }
    }

    /// The full check, for what a person reads. The vault is a copy: nothing is issued.
    private func changesWhenProtected(_ text: String, vault: SafePasteVault) -> Bool {
        var copy = vault
        let result = engine.protect(text, vault: &copy)
        return result.isBlocked || !Self.isSame(result.text, text)
    }

    /// The check for data of any format, which is full of identifiers that look random.
    private func showsSecret(_ text: String, vault: SafePasteVault) -> Bool {
        detector.containsSecret(in: text, includingEntropyTokens: false)
            || !vault.knownValues(in: Array(text.utf8)).isEmpty
    }

    // MARK: - Restore

    /// The clip with the values put back. Only the text is kept then: the other flavours still
    /// hold the placeholders.
    func restore(_ clip: SafePasteClip, vault: SafePasteVault, checksLinks: Bool) -> Restoration {
        var result = Restoration()
        var items: [SafePasteClip.Item] = []
        for item in clip.items {
            guard let text = item.text else {
                items.append(item)
                continue
            }
            let back = engine.restore(text, vault: vault, checksLinks: checksLinks)
            result.restored += back.restored
            result.unresolved += back.unresolved.count
            result.withheld += back.withheld.count
            items.append(back.restored > 0 ? .plain(back.text) : item)
        }
        // Only the text is kept, of every item: another flavour could carry a secret along.
        if result.restored > 0 {
            result.clip = SafePasteClip(
                items: items.map { item in item.text.map { .plain($0) } ?? item })
        }
        return result
    }
}
