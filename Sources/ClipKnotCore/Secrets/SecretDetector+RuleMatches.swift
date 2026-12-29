import Foundation

/// Applies the expression of a rule, where possible only at the places `SecretRuleStarts` names.
extension SecretDetector {
    /// A match of a rule, reduced to the capture group that holds the value.
    struct RuleMatch {
        let group: Int
        let value: Range<String.Index>
    }

    /// Everything the expression finds in `text`.
    static func matches(
        of rule: Rule, _ regex: NSRegularExpression, in text: String
    ) -> [RuleMatch] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            for group in rule.groups {
                if let value = indices(of: $0.range(at: group), in: text), !value.isEmpty {
                    return RuleMatch(group: group, value: value)
                }
            }
            return nil
        }
    }

    /// The same for a rule with a known start. `starts` belongs to `text`.
    static func matches(
        of rule: Rule, _ regex: NSRegularExpression, at starts: SecretRuleStarts, in text: String
    ) -> [RuleMatch] {
        var matches: [RuleMatch] = []
        starts.forEachCandidate(rule.start) { candidate in
            let window = Window(around: candidate, in: starts.bytes)
            guard
                let result = regex.firstMatch(
                    in: window.text,
                    // What stands in front is visible to the expression, but no start.
                    options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds],
                    range: window.range)
            else { return candidate.start }
            for group in rule.groups {
                let range = result.range(at: group)
                guard range.location != NSNotFound, range.length > 0 else { continue }
                matches.append(
                    RuleMatch(
                        group: group, value: indices(ofBytes: window.offsets(of: range), in: text)))
                break
            }
            return window.offsets(of: result.range).upperBound
        }
        return matches
    }

    static func indices(ofBytes offsets: Range<Int>, in text: String) -> Range<String.Index> {
        let bytes = text.utf8
        var lower = bytes.index(bytes.startIndex, offsetBy: offsets.lowerBound)
        var upper = bytes.index(lower, offsetBy: offsets.count)
        // The longest value a rule reads may start or end within a character.
        while lower > bytes.startIndex, lower < bytes.endIndex, bytes[lower] & 0xC0 == 0x80 {
            bytes.formIndex(before: &lower)
        }
        while upper < bytes.endIndex, bytes[upper] & 0xC0 == 0x80 { bytes.formIndex(after: &upper) }
        return lower..<upper
    }

    /// The part of a text an expression reads when it is tried at one place. A copy, because the
    /// expression converts the string it gets as a whole, for every call.
    private struct Window {
        let text: String
        /// From the candidate to the end.
        let range: NSRange
        private let start: Int
        private let isASCII: Bool

        init(around candidate: SecretRuleStarts.Candidate, in bytes: UnsafeBufferPointer<UInt8>) {
            func isWithinCharacter(_ index: Int) -> Bool {
                index < bytes.count && bytes[index] & 0xC0 == 0x80
            }
            var start = max(0, candidate.start - SecretRuleStarts.lookbehind)
            while isWithinCharacter(start) { start -= 1 }
            var end = min(bytes.count, candidate.end)
            while isWithinCharacter(end) { end += 1 }
            let part = bytes[start..<end]
            self.start = start
            text = String(decoding: part, as: UTF8.self)
            isASCII = part.allSatisfy { $0 < 0x80 }
            let before =
                isASCII
                ? candidate.start - start
                : text.utf16.distance(
                    from: text.startIndex,
                    to: text.utf8.index(text.startIndex, offsetBy: candidate.start - start))
            let length = isASCII ? part.count : text.utf16.count
            range = NSRange(location: before, length: length - before)
        }

        /// The bytes of the whole text for a range of UTF-16 units in the window.
        func offsets(of range: NSRange) -> Range<Int> {
            if isASCII {
                let lower = start + range.location
                return lower..<(lower + range.length)
            }
            let lower = text.utf16.index(text.startIndex, offsetBy: range.location)
            let upper = text.utf16.index(lower, offsetBy: range.length)
            return start + text.utf8.distance(from: text.startIndex, to: lower)..<start
                + text.utf8.distance(from: text.startIndex, to: upper)
        }
    }
}
