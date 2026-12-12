import Foundation

/// The language of the app's texts: the system's, or one the user picked in the settings.
///
/// The choice applies from the next launch. It is kept under `appLanguage`, and for a picked
/// language also written as `AppleLanguages`, which the system reads at launch. The own key is
/// needed because `AppleLanguages` also exists in the global domain: reading it back cannot tell
/// whether the user chose it. A language is added with one case here and one column in the string
/// catalog.
public enum AppLanguage: String, CaseIterable, Sendable {
    case system
    case de
    case en

    /// The defaults key that holds the choice.
    public static let defaultsKey = "appLanguage"

    private static let appleLanguagesKey = "AppleLanguages"

    /// The code the system knows the language by; `nil` for the system's own choice.
    public var languageCode: String? {
        switch self {
        case .system: nil
        case .de: "de"
        case .en: "en"
        }
    }

    /// The name in the picker. Languages are named in their own language, so a user who cannot
    /// read the current one still finds theirs.
    public var title: String {
        switch self {
        case .system: String(localized: "System")
        case .de: "Deutsch"
        case .en: "English"
        }
    }

    /// The stored choice. A missing or unknown value is the system's language.
    public static func stored(in defaults: UserDefaults) -> AppLanguage {
        defaults.string(forKey: defaultsKey).flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    /// Keeps the choice and passes it on to the system for the next launch.
    public func store(in defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
        if let languageCode {
            defaults.set([languageCode], forKey: Self.appleLanguagesKey)
        } else {
            defaults.removeObject(forKey: Self.appleLanguagesKey)
        }
    }
}
