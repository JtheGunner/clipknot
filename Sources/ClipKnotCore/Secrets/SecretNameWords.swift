/// The words of an identifier such as `awsSecretAccessKey` or `X-Api-Key`, and what they say about
/// the value behind it.
struct NameWords {
    private var words: [SecretWord] = []

    init(_ name: Slice<UnsafeBufferPointer<UInt8>>) {
        var word = SecretWord()
        var previousIsLower = false
        for byte in name {
            let isUpper = byte >= 0x41 && byte <= 0x5A
            let isLower = byte >= 0x61 && byte <= 0x7A
            if !isUpper && !isLower || isUpper && previousIsLower {
                if word.count > 0 { words.append(word) }
                word = SecretWord()
            }
            if isUpper || isLower { word.append(byte | 0x20) }
            previousIsLower = isLower
        }
        if word.count > 0 { words.append(word) }
    }

    static func set(_ words: String) -> SecretWordSet { SecretWordSet(words) }

    private static let strongWords = set(
        "secret secrets token passwd password passwort pwd passphrase passcode kennwort credential "
            + "credentials apikey accesskey secretkey authtoken accesstoken privatekey bearer "
            + "authorization apitoken clientsecret apisecret authkey licensekey encryptionkey pat "
            + "appsecret apppassword userpassword dbpassword refreshtoken signingkey webhooksecret "
            + "masterkey sharedkey sessiontoken personaltoken deploytoken bottoken appkey pass pw")
    /// These only count next to one of the words that follow.
    private static let weakWords = set("key auth keys signature dsn sig authentication")
    private static let keyCompanions = set(
        "api access secret private client app application auth license signing encryption master "
            + "service account admin shared subscription consumer integration deploy server rest "
            + "write admin user session webhook aes hmac jwt ssh account storage project team org")
    /// Words after which a name means something else than the credential itself.
    private static let otherEndings = set(
        "id ids name names type types count length len size url uri path file index hash digest "
            + "checksum expiry expires expiration ttl prefix header field label hint policy "
            + "endpoint provider version regex pattern format limit limits usage class kind "
            + "algorithm alg public")
    /// Words that make a name one of parsing, layout or lists.
    private static let otherWords = set(
        "public primary foreign keyboard hotkey keyword keywords sort partition cache i18n "
            + "translation tokenizer tokenize csrf hash checksum digest sha integrity fingerprint "
            + "thumbprint idempotency etag commit revision "
            + "publishable site")

    func holds(any others: SecretWordSet) -> Bool { words.contains(where: others.contains) }

    /// Whether any word is one of a credential, or `key` next to a word that makes it one.
    var speakOfCredential: Bool {
        holds(any: Self.strongWords) || words.contains(where: Self.isJoined)
            || holds(any: Self.weakWords) && holds(any: Self.keyCompanions)
    }

    private static let token = SecretWord("token".utf8)
    private static let listWords = set("page next continuation cursor cont sync prev previous")

    /// `nextPageToken` names a place in a list, at least as the parameter of a query.
    var isPageToken: Bool { words.last == Self.token && holds(any: Self.listWords) }

    var isSignature: Bool { words.last == Self.signature }
    private static let signature = SecretWord("signature".utf8)

    func strength() -> SecretScan.NameStrength {
        guard let last = words.last else { return .none }
        if words.contains(where: Self.otherWords.contains) { return .none }
        if Self.otherEndings.contains(last) { return .weak }
        if words.contains(where: Self.strongWords.contains) { return .strong }
        if words.contains(where: Self.isJoined) { return .strong }
        if words.contains(where: Self.weakWords.contains) {
            return words.contains(where: Self.keyCompanions.contains) ? .strong : .weak
        }
        return .none
    }

    private static let joinedEndings = [
        "secret", "token", "password", "passwd", "passwort", "apikey",
    ]
    .map { SecretWord($0.utf8) }

    /// `mytoken`, `dbpassword`: written as one word.
    private static func isJoined(_ word: SecretWord) -> Bool {
        joinedEndings.contains { word.count > $0.count && word.hasSuffix($0) }
    }
}
