/// A set of ASCII characters.
struct ASCIISet: Sendable {
    private var low: UInt64 = 0
    private var high: UInt64 = 0

    init(_ characters: String) {
        for byte in characters.utf8 { insert(byte) }
    }

    func contains(_ byte: UInt8) -> Bool {
        byte < 64 ? low >> UInt64(byte) & 1 == 1 : byte < 128 && high >> UInt64(byte - 64) & 1 == 1
    }

    static func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }

    private mutating func insert(_ byte: UInt8) {
        if byte < 64 {
            low |= 1 << UInt64(byte)
        } else if byte < 128 {
            high |= 1 << UInt64(byte - 64)
        }
    }

    static let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    static let lower = "abcdefghijklmnopqrstuvwxyz"
    static let digits = "0123456789"

    static let decimal = ASCIISet(digits)
    static let letters = ASCIISet(upper + lower)
    static let lowercase = ASCIISet(lower)
    static let hex = ASCIISet(digits + "abcdefABCDEF")
    static let upperAlphanumeric = ASCIISet(upper + digits)
    static let alphanumeric = ASCIISet(upper + lower + digits)
    static let word = ASCIISet(upper + lower + digits + "_")
    static let url = ASCIISet(upper + lower + digits + "_-")
    static let dotted = ASCIISet(upper + lower + digits + "_-.")
    static let base64 = ASCIISet(upper + lower + digits + "+/=")
    static let base64List = ASCIISet(upper + lower + digits + "+/=_,")
    static let base64URL = ASCIISet(upper + lower + digits + "+/=_-")
    static let any = ASCIISet(upper + lower + digits + "+/=_-.~%")
}

/// A documented key format: a fixed start and what may follow it.
struct SecretTokenFormat: Sendable {
    let prefix: [UInt8]
    let characters: ASCIISet
    /// How many characters follow the prefix.
    let length: ClosedRange<Int>
    let kind: SecretKind
    /// A start that is also a word (`key`, `test`) needs a random rest to count.
    let needsRandomRest: Bool

    init(
        _ prefix: String, _ characters: ASCIISet, _ length: ClosedRange<Int>,
        _ kind: SecretKind = .highEntropyToken, random: Bool = false
    ) {
        self.prefix = Array(prefix.utf8)
        self.characters = characters
        self.length = length
        self.kind = kind
        needsRandomRest = random
    }

    /// Longest prefix first where one starts like another. From the public documentation of the
    /// services; a service that is missing here is still found by the shape of its keys.
    static let all: [SecretTokenFormat] = own + SecretServiceFormats.all

    private static let own: [SecretTokenFormat] = [
        // Services with a kind of their own.
        .init("sk-ant-", .url, 20...512, .anthropicKey),
        .init("sk-proj-", .url, 20...512, .openAIKey, random: true),
        .init("sk-svcacct-", .url, 20...512, .openAIKey, random: true),
        .init("sk-admin-", .url, 20...512, .openAIKey, random: true),
        .init("sk-or-", .url, 20...512, random: true),
        .init("sk-lf-", .url, 20...512, random: true),
        .init("ghp_", .alphanumeric, 36...255, .githubToken),
        .init("gho_", .alphanumeric, 36...255, .githubToken),
        .init("ghu_", .alphanumeric, 36...255, .githubToken),
        .init("ghs_", .alphanumeric, 36...255, .githubToken),
        .init("ghr_", .alphanumeric, 36...255, .githubToken),
        .init("github_pat_", .word, 22...255, .githubToken),
        .init("AKIA", .upperAlphanumeric, 16...16, .awsAccessKeyID),
        .init("ASIA", .upperAlphanumeric, 16...16, .awsAccessKeyID),
        .init("ABIA", .upperAlphanumeric, 16...16, .awsAccessKeyID, random: true),
        .init("ACCA", .upperAlphanumeric, 16...16, .awsAccessKeyID, random: true),
        .init("xoxa-", .url, 10...255, .slackToken),
        .init("xoxb-", .url, 10...255, .slackToken),
        .init("xoxe-", .url, 10...255, .slackToken),
        .init("xoxe.xoxb-", .url, 10...255, .slackToken),
        .init("xoxe.xoxp-", .url, 10...255, .slackToken),
        .init("xoxo-", .url, 10...255, .slackToken),
        .init("xoxp-", .url, 10...255, .slackToken),
        .init("xoxr-", .url, 10...255, .slackToken),
        .init("xoxs-", .url, 10...255, .slackToken),
        .init("xapp-", .url, 20...255, .slackToken, random: true),
        .init("glpat-", .dotted, 20...255, .gitlabToken),
        .init("gldt-", .url, 20...255, .gitlabToken),
        .init("glrt-", .dotted, 20...255, .gitlabToken),
        .init("glrtr-", .dotted, 20...255, .gitlabToken),
        .init("glcbt-", .url, 20...255, .gitlabToken),
        .init("glptt-", .url, 20...255, .gitlabToken),
        .init("glft-", .url, 20...255, .gitlabToken),
        .init("glimt-", .url, 20...255, .gitlabToken),
        .init("glagent-", .dotted, 20...255, .gitlabToken),
        .init("gloas-", .url, 20...255, .gitlabToken),
        .init("glsoat-", .url, 20...255, .gitlabToken),
        .init("GR1348941", .url, 20...255, .gitlabToken),
        .init("sk_live_", .alphanumeric, 16...255, .stripeKey),
        .init("rk_live_", .alphanumeric, 16...255, .stripeKey),
        .init("sk_test_", .alphanumeric, 16...255, .stripeKey, random: true),
        .init("rk_test_", .alphanumeric, 16...255, .stripeKey, random: true),
        .init("sk_prod_", .alphanumeric, 16...255, .stripeKey, random: true),
        .init("rk_prod_", .alphanumeric, 16...255, .stripeKey, random: true),
        .init("AIza", .url, 35...35, .googleAPIKey),

        // Everything else is a "secret token".
        .init("whsec_", .base64, 24...255, random: true),
        .init("GOCSPX-", .url, 20...64),
        .init("ya29.", .dotted, 30...2048, random: true),
        .init("hf_", .alphanumeric, 30...64, random: true),
        .init("api_org_", .alphanumeric, 30...64, random: true),
        .init("dop_v1_", .hex, 64...64),
        .init("doo_v1_", .hex, 64...64),
        .init("dor_v1_", .hex, 64...64),
        .init("shpat_", .hex, 32...64),
        .init("shpca_", .hex, 32...64),
        .init("shppa_", .hex, 32...64),
        .init("shpss_", .hex, 32...64),
        .init("shptka_", .hex, 32...64),
        .init("pul-", .hex, 40...64),
        .init("rubygems_", .hex, 48...48),
        .init("npm_", .alphanumeric, 36...36, random: true),
        .init("pypi-", .url, 50...1024, random: true),
        .init("dapi", .hex, 32...34, random: true),
        .init("dckr_pat_", .url, 27...64),
        .init("dckr_oat_", .url, 27...64),
        .init("v1.0-", .url, 170...200),
        .init("SG.", .dotted, 40...100, random: true),
        .init("key-", .hex, 32...32),
        .init("pubkey-", .hex, 32...32),
        .init("sq0atp-", .url, 22...64),
        .init("sq0csp-", .url, 22...64),
        .init("sq0idp-", .url, 22...64),
        .init("EAAA", .url, 56...80, random: true),
        .init("EAAC", .alphanumeric, 80...400, random: true),
        .init("ntn_", .alphanumeric, 40...64, random: true),
        .init("secret_", .alphanumeric, 32...64, random: true),
        .init("lin_api_", .alphanumeric, 32...64),
        .init("lin_oauth_", .alphanumeric, 32...80),
        .init("figd_", .url, 30...64),
        .init("PMAK-", .url, 50...80),
        .init("NRAK-", .alphanumeric, 27...27),
        .init("NRJS-", .alphanumeric, 19...19),
        .init("NRII-", .url, 32...32),
        .init("glsa_", .word, 41...64),
        .init("glc_", .base64, 32...400, random: true),
        .init("sntrys_", .base64URL, 40...500, random: true),
        .init("sntryu_", .hex, 64...64),
        .init("sntrya_", .hex, 64...64),
        .init("dp.pt.", .alphanumeric, 40...64),
        .init("dp.st.", .dotted, 40...100),
        .init("dp.ct.", .alphanumeric, 40...64),
        .init("dp.sa.", .alphanumeric, 40...64),
        .init("pscale_tkn_", .dotted, 32...64),
        .init("pscale_oauth_", .dotted, 32...64),
        .init("pscale_pw_", .dotted, 32...64),
        .init("pnu_", .alphanumeric, 36...36),
        .init("rdme_", .alphanumeric, 60...80),
        .init("xkeysib-", .url, 80...90),
        .init("xsmtpsib-", .url, 80...90),
        .init("shippo_live_", .hex, 40...40),
        .init("shippo_test_", .hex, 40...40),
        .init("tfp_", .dotted, 40...70, random: true),
        .init("hvs.", .url, 24...300, random: true),
        .init("hvb.", .url, 90...300, random: true),
        .init("hvr.", .url, 24...300, random: true),
        .init("AGE-SECRET-KEY-1", .upperAlphanumeric, 58...58),
        .init("ATATT3", .base64URL, 100...250),
        .init("ATCTT3", .base64URL, 100...250),
        .init("ATBB", .alphanumeric, 32...32, random: true),
        .init("CFPAT-", .url, 40...50),
        .init("dt0c01.", .dotted, 80...100),
        .init("duffel_live_", .base64URL, 40...50),
        .init("duffel_test_", .base64URL, 40...50),
        .init("EZAK", .alphanumeric, 54...54, random: true),
        .init("EZTK", .alphanumeric, 54...54, random: true),
        .init("FLWSECK-", .url, 30...50, random: true),
        .init("FLWSECK_TEST-", .url, 12...50, random: true),
        .init("fio-u-", .base64URL, 64...64),
        .init("API-", .upperAlphanumeric, 25...32, random: true),
        .init("sha256~", .url, 43...43),
        .init("pplx-", .alphanumeric, 40...64, random: true),
        .init("gsk_", .alphanumeric, 40...64, random: true),
        .init("xai-", .alphanumeric, 60...100, random: true),
        .init("r8_", .alphanumeric, 37...40, random: true),
        .init("tvly-", .url, 20...64, random: true),
        .init("lsv2_", .word, 40...60, random: true),
        .init("sbp_", .hex, 40...40),
        .init("sb_secret_", .word, 20...64, random: true),
        .init("re_", .word, 24...40, random: true),
        .init("phx_", .alphanumeric, 40...64, random: true),
        .init("sgp_", .word, 40...80, random: true),
        .init("sqp_", .hex, 40...40),
        .init("squ_", .hex, 40...40),
        .init("sqa_", .hex, 40...40),
        .init("sl.", .dotted, 100...1500, random: true),
        .init("HRKU-", .url, 36...64, random: true),
        .init("tskey-", .url, 20...80, random: true),
        .init("ops_eyJ", .base64URL, 200...4096),
        .init("LTAI", .alphanumeric, 12...26, random: true),
        .init("AKID", .alphanumeric, 32...36, random: true),
        .init("p8e-", .alphanumeric, 32...32),
        .init("CLOJARS_", .alphanumeric, 60...60),
        .init("AKCp", .alphanumeric, 60...80, random: true),
        .init("oy2", .alphanumeric, 43...43, random: true),
        .init("pat-na1-", .url, 36...36),
        .init("pat-eu1-", .url, 36...36),
        .init("live_", .url, 32...64, random: true),
        .init("test_", .url, 32...64, random: true),
        .init("tk-us-", .url, 40...60),
        .init("ico-", .alphanumeric, 32...32, random: true),
        .init("sm_aat_", .alphanumeric, 16...40, random: true),
        .init("access-sandbox-", .url, 36...36),
        .init("access-production-", .url, 36...36),
        .init("AQVN", .url, 35...50, random: true),
        .init("rzp_live_", .alphanumeric, 14...20, random: true),
        .init("apify_api_", .alphanumeric, 32...50, random: true),
        .init("bkua_", .hex, 40...40),
        .init("waka_", .url, 36...36),
        .init("BBFF-", .alphanumeric, 30...40, random: true),
        .init("xaat-", .url, 36...36),
        .init("xapt-", .url, 36...36),
        .init("ddp_", .alphanumeric, 32...40, random: true),
        .init("ddw_", .alphanumeric, 32...40, random: true),
        .init("nfp_", .alphanumeric, 36...40, random: true),
        .init("napi_", .alphanumeric, 60...70, random: true),
        .init("pcsk_", .word, 50...80, random: true),
        .init("tr_dev_", .alphanumeric, 20...30, random: true),
        .init("tr_prod_", .alphanumeric, 20...30, random: true),
        .init("rnd_", .alphanumeric, 28...40, random: true),
        .init("endr+", .url, 16...16),
        .init("dnkey-", .url, 60...90),
        .init("octopus-", .upperAlphanumeric, 25...40, random: true),
        .init("acsc_", .word, 24...80, random: true),
        .init("pk.eyJ", .dotted, 60...300),
        .init("sk.eyJ", .dotted, 60...300),
        .init("AAAAAAAAAAAAAAAAAAAAA", .any, 60...140, random: true),
        // What Windows encrypts for a user: the password in an .rdp file, a SecureString.
        .init("01000000D08C9DDF0115D1118C7A00C04FC297EB", .hex, 8...8_192),
        .init("01000000d08c9ddf0115d1118c7a00c04fc297eb", .hex, 8...8_192),
        .init("AQAAANCMnd8BFdERjHoAwE/Cl+s", .base64, 20...8_192),
        .init("FlyV1 fm2_", .base64List, 80...2000, random: true),
        .init("FlyV1 fm1", .base64List, 80...2000, random: true),
        .init("fm2_", .base64, 80...1000, random: true),
        .init("fo1_", .url, 43...43),
        .init("sgpat", .word, 40...80, random: true),
        .init("eyJrIjoi", .base64, 60...400),
        .init("1//0", .url, 40...110, random: true),
    ]
}
