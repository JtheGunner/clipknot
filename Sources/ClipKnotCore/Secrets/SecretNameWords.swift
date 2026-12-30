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

    /// `DB_PASS`, `mysqlPassword`, not `passwordHasher` or `API_TOKEN`.
    var namesPassword: Bool {
        guard let last = words.last else { return false }
        return Self.passwordEndings.contains { last.hasSuffix($0) }
    }

    private static let passwordEndings = [
        "pass", "passwd", "password", "passwort", "kennwort", "pw", "pwd",
    ].map { SecretWord($0.utf8) }

    var count: Int { words.count }

    func areAll(in other: NameWords) -> Bool { words.allSatisfy(other.words.contains) }

    func ends(in endings: SecretWordSet) -> Bool { words.last.map(endings.contains) ?? false }

    static func set(_ words: String) -> SecretWordSet { SecretWordSet(words) }

    private static let strongWords = set(
        "secret secrets token passwd password passwort pwd passphrase passcode kennwort credential "
            + "credentials apikey accesskey secretkey authtoken accesstoken privatekey bearer "
            + "authorization apitoken clientsecret apisecret authkey licensekey encryptionkey pat "
            + "appsecret apppassword userpassword dbpassword refreshtoken signingkey webhooksecret "
            + "masterkey sharedkey sessiontoken personaltoken deploytoken bottoken appkey pass pw "
            + "passwrd passwd pswd psswd pword passw psw userpwd dbpwd dbpass "
            + "cred creds skey serverkey secretaccesskey projectkey writekey licencekey apptoken "
            + "psk wpapsk sudopass sshpass bindpw rootpw senha contrasena clave motdepasse otp totp "
            + "mdp wachtwoord haslo parola lozinka "
            + "remotepass localpass smtppass imappass mailpass vpnpass ftppass wifipass sharedsecret "
            + "passkey pepper privkey seckey presharedkey apipassword rootpassword adminpassword")
    /// These only count next to one of the words that follow.
    private static let weakWords = set("key auth keys signature dsn sig authentication")
    private static let keyCompanions = set(
        "api access secret private client app application auth license signing encryption master "
            + "service account admin shared subscription consumer integration deploy server rest "
            + "write admin user session webhook aes hmac jwt ssh account storage project team org "
            + "record tracking env environment sdk bot channel tenant partner merchant "
            + "developer dev prod production staging live sandbox license licence bearer "
            + "unseal gossip join recovery backup ingest agent wifi wpa wlan cipher des priv "
            + "activation tacacs radius ospf bgp ipsec vpn enrollment registration bootstrap "
            + "unlock")
    /// A code or a seed is a credential only next to these.
    private static let codes = set("code codes seed")
    private static let codeCompanions = set(
        "access activation unlock recovery backup auth security wallet totp otp hsm secret")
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

    private static let networks = set("wifi wlan ssid")
    private static let wi = SecretWord("wi".utf8)
    private static let fi = SecretWord("fi".utf8)

    /// Whether a wireless network is named. `WiFi` and `Wi-Fi` are two words here.
    var namesNetwork: Bool {
        holds(any: Self.networks)
            || zip(words, words.dropFirst()).contains { $0 == Self.wi && $1 == Self.fi }
    }

    /// Whether any word is one of a credential, or `key` next to a word that makes it one.
    var speakOfCredential: Bool {
        holds(any: Self.strongWords) || words.contains(where: Self.isJoined)
            || holds(any: Self.weakWords) && holds(any: Self.keyCompanions)
    }

    private static let token = SecretWord("token".utf8)
    private static let listWords = set("page next continuation cursor cont sync prev previous")

    /// Whether a service that hands out keys is named, so clearly that the name alone says so.
    var namesService: Bool {
        if holds(any: SecretServiceNames.distinct) { return true }
        return zip(words, words.dropFirst()).contains {
            $0.count + $1.count <= 16 && SecretServiceNames.pairs.contains($0 + $1)
        }
    }

    /// The same for a name next to `key`, where words such as `box` count as well.
    private var namesServiceOfKey: Bool {
        holds(any: SecretServiceNames.ambiguous) || namesService
    }

    private static let keyWord = SecretWord("key".utf8)

    /// Whether the name is only `key`, or `key` behind words that leave open what it opens.
    var endsWithKey: Bool { words.last == Self.keyWord }

    private static let tokensWord = SecretWord("tokens".utf8)

    /// `tokens: …` mostly counts them, so only a value that is no number makes it a list of keys.
    var endsWithTokens: Bool { words.last == Self.tokensWord }

    private static let passwordWords = set(
        "password passwd passwort pwd pswd psw passw passwrd pword pass pw kennwort senha clave "
            + "contrasena mdp motdepasse passphrase dbpassword userpassword rootpassword "
            + "adminpassword psk wpapsk sudopass sshpass bindpw rootpw remotepass localpass smtppass "
            + "imappass mailpass vpnpass ftppass wifipass")

    private static let password = SecretWord("password".utf8)

    /// Whether the name is one of a password rather than of a key.
    var endsWithPassword: Bool {
        words.last.map { word in
            Self.passwordWords.contains(word) || word.hasSuffix(Self.password)
        } ?? false
    }

    private static let loginWords = set("login session sessionid sessid sid")
    /// Whether a long random value behind the name lets somebody in: `sonar.login`, `my_session`.
    var namesLogin: Bool { words.last.map(Self.loginWords.contains) ?? false }

    private static let issuedWords = set(
        "key keys token apikey apitoken accesskey accesstoken authtoken authkey appkey")
    private static let chosenWords = set("secret django encryption master")
    /// Whether a service issued the value, so that it holds no mark a person or a generator of
    /// passwords would use.
    var namesIssuedKey: Bool {
        guard let last = words.last, !holds(any: Self.chosenWords) else { return false }
        return Self.issuedWords.contains(last) || Self.isJoined(last) && !endsWithPassword
    }

    private static let pairWords = set("auth authorization basic")
    /// Whether the value may be a user and a password in Base64.
    var speaksOfPair: Bool { words.last.map(Self.pairWords.contains) ?? false }

    private static let clientWords = set("client api sdk bot")
    var namesClient: Bool { words.last.map(Self.clientWords.contains) ?? false }

    var isApplicationID: Bool { words == [Self.applicationID] }
    private static let applicationID = SecretWord("appid".utf8)

    private static let events = set("request trace span version correlation amz")
    private static let id = SecretWord("id".utf8)

    /// `X-Request-Id`, `TraceId`, `x-amz-version-id`: the ID of something that happened once.
    var namesEvent: Bool {
        words.last == Self.id && words.dropLast().last.map(Self.events.contains) ?? false
    }

    /// Whether any word says that the value is a digest or belongs to one.
    var namesHash: Bool { words.contains(where: Self.otherWords.contains) }

    var isHarmless: Bool {
        words.contains(where: Self.otherWords.contains)
            || words.last.map(Self.otherEndings.contains) ?? false
    }

    /// `nextPageToken` names a place in a list, at least as the parameter of a query.
    var isPageToken: Bool { words.last == Self.token && holds(any: Self.listWords) }

    var isSignature: Bool { words.last == Self.signature || words == [Self.shortSignature] }
    private static let shortSignature = SecretWord("sig".utf8)
    private static let signature = SecretWord("signature".utf8)

    /// `SMTP_PASS`: as the last word of a name, not as the verb of a sentence.
    var endsWithPass: Bool { words.last == Self.pass }
    private static let pass = SecretWord("pass".utf8)

    /// How clearly the name speaks of a credential.
    func strength() -> SecretScan.NameStrength {
        guard let last = words.last else { return .none }
        if words.contains(where: Self.otherWords.contains) { return .none }
        if Self.otherEndings.contains(last) { return .weak }
        if words.contains(where: Self.strongWords.contains) { return .strong }
        if words.contains(where: Self.isJoined) { return .strong }
        if Self.codes.contains(last), words.contains(where: Self.codeCompanions.contains) {
            return .strong
        }
        if words.contains(where: Self.weakWords.contains) {
            if words.contains(where: Self.keyCompanions.contains) { return .strong }
            return namesServiceOfKey ? .strong : .weak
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
