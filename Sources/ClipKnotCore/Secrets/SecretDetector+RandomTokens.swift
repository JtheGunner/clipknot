import Foundation

/// The long random runs of a text: what of them is a secret by its look alone.
extension SecretDetector {
    typealias Token = Slice<UnsafeBufferPointer<UInt8>>

    func randomTokens(
        _ scan: SecretScan, in text: String, bytes: UnsafeBufferPointer<UInt8>
    ) -> [Claim] {
        var tokens: [Claim] = []
        var ordinaryParts: OrdinaryURLParts?
        for run in scan.longRuns {
            var start = run.lowerBound
            while run.upperBound - start >= 30 {
                let end = min(run.upperBound, start + 4_096)
                let token = start..<end
                start = end
                guard isHighEntropySecret(bytes[token], before: bytes[..<token.lowerBound])
                else { continue }
                if ordinaryParts == nil { ordinaryParts = OrdinaryURLParts(in: text) }
                let range = Self.indices(ofBytes: token, in: text)
                guard ordinaryParts?.contains(range.lowerBound) == false else { continue }
                tokens.append(
                    claim(kind: .highEntropyToken, confidence: .medium, range: range, in: text))
            }
        }
        return tokens
    }

    /// `token` consists of ASCII characters.
    private func isHighEntropySecret(_ token: Token, before: Token) -> Bool {
        guard token.first != UInt8(ascii: "/"), !before.suffix(7).elementsEqual("base64,".utf8),
            !Self.isIntegrity(token), !Self.isHashOrIdentifier(token), !Self.isSlug(token),
            token.contains(where: ASCIISet.decimal.contains),
            token.contains(where: Self.isLetter)
        else { return false }
        return SecretRandomness(token).bitsPerCharacter >= Self.minimumBitsPerCharacter
            && Self.shannonEntropy(of: token) >= entropyThreshold
    }

    /// Names made of words, also with numbers in them, stay below this.
    private static let minimumBitsPerCharacter = 3.0

    /// `sha256-…`, as in the attributes of a script.
    private static func isIntegrity(_ token: Token) -> Bool {
        guard token.starts(with: "sha".utf8) else { return false }
        let digits = token.dropFirst(3).prefix(while: ASCIISet.decimal.contains)
        return 1...3 ~= digits.count && token.dropFirst(3 + digits.count).first == 0x2D
    }

    /// Hex digests (MD5, SHA-1/224/256/384/512), commit IDs and UUIDs are random-looking but
    /// harmless, also when they follow a short label ("build-<sha1>", "Linux-node-<sha256>").
    private static func isHashOrIdentifier(_ token: Token) -> Bool {
        var hasDigest = false
        var hasLongLabel = false
        var lengths: [Int] = []
        for segment in token.split(whereSeparator: { $0 == 0x2D || $0 == 0x5F }) {
            let isHex = segment.allSatisfy(ASCIISet.hex.contains)
            if isHex, hashLengths.contains(segment.count) || segment.count >= 40 {
                hasDigest = true
            } else if segment.count > 12 {
                hasLongLabel = true
            }
            lengths.append(isHex ? segment.count : 0)
        }
        if hasDigest, !hasLongLabel { return true }
        return lengths == [8, 4, 4, 4, 12] && token.count == 36 && !token.contains(0x5F)
    }

    private static let hashLengths = [32, 40, 56, 64, 96, 128]

    /// Many short, mostly alphabetic segments read like a URL slug or branch name, not a key.
    private static func isSlug(_ token: Token) -> Bool {
        var segments = 0
        var words = 0
        for segment in token.split(whereSeparator: { "-_/".utf8.contains($0) }) {
            guard segment.count <= 14 else { return false }
            segments += 1
            if segment.allSatisfy(isLetter) { words += 1 }
        }
        return segments >= 4 && Double(words) / Double(segments) >= 0.7
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A
    }

    static func shannonEntropy(_ value: String) -> Double { shannonEntropy(of: value.utf8) }

    /// In bits per byte.
    private static func shannonEntropy(of value: some Collection<UInt8>) -> Double {
        withUnsafeTemporaryAllocation(of: Int.self, capacity: 256) { counts in
            counts.initialize(repeating: 0)
            for byte in value { counts[Int(byte)] += 1 }
            let length = Double(value.count)
            return counts.reduce(0) { sum, count in
                guard count > 0 else { return sum }
                let probability = Double(count) / length
                return sum - probability * log2(probability)
            }
        }
    }
}
