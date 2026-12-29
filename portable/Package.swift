// swift-tools-version: 6.0
import PackageDescription

// Builds the part of ClipKnotCore that needs no macOS framework, from the same source files as the
// app, for Linux, Windows and WebAssembly. `Sources/ClipKnotCore` is a symbolic link.
let package = Package(
    name: "ClipKnotPortable",
    products: [
        .executable(name: "safe-paste-engine", targets: ["safe-paste-engine"])
    ],
    targets: [
        // SHA-256 under the module name the shared sources import on macOS.
        .target(name: "CryptoKit"),
        .target(
            name: "ClipKnotCore", dependencies: ["CryptoKit"],
            sources: [
                "SafePaste",
                "Secrets/SecretDetector.swift",
                "Secrets/SecretDetector+CredentialForms.swift",
                "Secrets/SecretDetector+Messages.swift",
                "Secrets/SecretDetector+RequiredLiterals.swift",
                "Secrets/SecretDetector+ShellWords.swift",
                "Secrets/SecretDetector+URLs.swift",
                "Secrets/SecretMatch.swift",
                "Secrets/SecretValueJudgement.swift",
                "Snippets/AssignedValueScanner.swift",
                "Snippets/SnippetAnonymizer.swift",
                "Storage/ContentHashing.swift",
            ]),
        .executableTarget(
            name: "safe-paste-engine", dependencies: ["ClipKnotCore"],
            linkerSettings: [
                // A library that stays loaded, instead of a program that runs once.
                .unsafeFlags(
                    ["-Xclang-linker", "-mexec-model=reactor", "-Xlinker", "--strip-all"],
                    .when(platforms: [.wasi]))
            ]),
        .testTarget(name: "SafePasteTests", dependencies: ["ClipKnotCore"]),
    ]
)
