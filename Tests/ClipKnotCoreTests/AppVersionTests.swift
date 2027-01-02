import Foundation
import Testing

@testable import ClipKnotCore

@Suite struct AppVersionTests {
    private let system = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)

    @Test func readsVersionAndBuildOfTheBundle() {
        let version = AppVersion(infoDictionary: [
            "CFBundleShortVersionString": "0.7.1", "CFBundleVersion": "701",
        ])
        #expect(version.version == "0.7.1")
        #expect(version.build == "701")
    }

    @Test(arguments: [nil, [:], ["CFBundleShortVersionString": ""], ["CFBundleVersion": "701"]])
    func withoutAVersionItIsADevelopmentBuild(dictionary: [String: String]?) {
        let version = AppVersion(infoDictionary: dictionary)
        #expect(version.version == nil)
        #expect(version.build == nil)
    }

    @Test func theDiagnosticTextNamesVersionSystemAndArchitecture() {
        let version = AppVersion(infoDictionary: [
            "CFBundleShortVersionString": "0.7.1", "CFBundleVersion": "701",
        ])
        #expect(
            version.diagnosticText(operatingSystem: system, architecture: "arm64")
                == "ClipKnot 0.7.1 (701)\nmacOS 27.3.0\narm64")
    }

    @Test func theDiagnosticTextLeavesOutAMissingBuildNumber() {
        let version = AppVersion(infoDictionary: ["CFBundleShortVersionString": "0.7.1"])
        #expect(
            version.diagnosticText(operatingSystem: system, architecture: "x86_64")
                == "ClipKnot 0.7.1\nmacOS 27.3.0\nx86_64")
    }

    @Test func theDiagnosticTextMarksADevelopmentBuild() {
        #expect(
            AppVersion(infoDictionary: nil)
                .diagnosticText(operatingSystem: system, architecture: "arm64")
                == "ClipKnot development build\nmacOS 27.3.0\narm64")
    }

    @Test func theCurrentArchitectureIsKnown() {
        #expect(["arm64", "x86_64"].contains(AppVersion.currentArchitecture))
    }
}
