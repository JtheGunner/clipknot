import Foundation

/// The version of the running app, as its bundle states it. A build without a bundle, such as
/// `swift run`, has none and counts as a development build.
public struct AppVersion: Equatable, Sendable {
    public let version: String?
    /// The build number; nil whenever there is no version.
    public let build: String?

    public init(infoDictionary: [String: Any]?) {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String
        self.version = version.flatMap { $0.isEmpty ? nil : $0 }
        let build = infoDictionary?["CFBundleVersion"] as? String
        self.build = self.version == nil ? nil : build
    }

    /// The version with its build number, such as "0.7.1 (701)"; nil for a development build.
    public var number: String? {
        version.map { version in build.map { "\(version) (\($0))" } ?? version }
    }

    /// What a problem report needs: app version, system and processor, and nothing personal.
    /// It is English in every language of the app, as it goes into an issue.
    public func diagnosticText(
        operatingSystem: OperatingSystemVersion, architecture: String
    ) -> String {
        let app = "\(AppInfo.name) \(number ?? "development build")"
        let system = [
            operatingSystem.majorVersion, operatingSystem.minorVersion,
            operatingSystem.patchVersion,
        ].map(String.init).joined(separator: ".")
        return "\(app)\nmacOS \(system)\n\(architecture)"
    }

    /// The architecture the app runs as.
    public static var currentArchitecture: String {
        #if arch(arm64)
            "arm64"
        #else
            "x86_64"
        #endif
    }
}
