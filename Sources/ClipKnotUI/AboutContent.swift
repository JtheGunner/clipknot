import ClipKnotCore
import Foundation

extension OwnCopyWriter {
    /// Copies what a problem report needs. Like every copy of the app it is marked as ClipKnot's
    /// own, so it does not turn up in the clipboard history.
    @discardableResult
    func copyDiagnostics(of version: AppVersion) -> Bool {
        copy(
            version.diagnosticText(
                operatingSystem: ProcessInfo.processInfo.operatingSystemVersion,
                architecture: AppVersion.currentArchitecture))
    }
}

/// The pages of the project, opened in the browser from the "About" pane.
enum ProjectLink: CaseIterable {
    case repository, releases, documentation, reportIssue, sponsor

    private static let repositoryAddress = "https://github.com/JtheGunner/clipknot"

    var title: String {
        switch self {
        case .repository: "GitHub"
        case .releases: String(localized: "What’s new")
        case .documentation: String(localized: "Documentation")
        case .reportIssue: String(localized: "Report a problem")
        case .sponsor: String(localized: "Support development")
        }
    }

    var url: URL {
        let address =
            switch self {
            case .repository: Self.repositoryAddress
            case .releases: "\(Self.repositoryAddress)/releases"
            case .documentation: "\(Self.repositoryAddress)#readme"
            case .reportIssue: "\(Self.repositoryAddress)/issues/new"
            case .sponsor: "https://github.com/sponsors/JtheGunner"
            }
        return URL(string: address)!
    }
}

/// A license that ships with the app. `scripts/bundle-app.sh` puts the texts into the bundle.
enum LicenseDocument: CaseIterable, Identifiable {
    case clipKnot, sqlCipher

    var id: Self { self }

    var title: String {
        switch self {
        case .clipKnot: "ClipKnot"
        // The license file of SQLCipher also covers the SQLite code it is built from.
        case .sqlCipher: String(localized: "SQLCipher and SQLite")
        }
    }

    /// What VoiceOver reads for the button that shows the text; the buttons look alike.
    var showLabel: String {
        String(localized: "Show the \(title) license")
    }

    /// The file name below `Contents/Resources/Licenses`.
    var fileName: String {
        switch self {
        case .clipKnot: "ClipKnot.txt"
        case .sqlCipher: "SQLCipher.txt"
        }
    }

    /// Where the text can be read when the build carries none.
    var onlineURL: URL {
        let address =
            switch self {
            case .clipKnot: "https://github.com/JtheGunner/clipknot/blob/main/LICENSE"
            case .sqlCipher: "https://www.zetetic.net/sqlcipher/license/"
            }
        return URL(string: address)!
    }

    /// The bundled text; nil for a build without it, such as `swift run`.
    func text(in resources: URL?) -> String? {
        guard let resources else { return nil }
        let file = resources.appendingPathComponent("Licenses").appendingPathComponent(fileName)
        return try? String(contentsOf: file, encoding: .utf8)
    }
}
