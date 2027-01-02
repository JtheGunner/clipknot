// swift-tools-version: 6.0
import PackageDescription

// Builds the part of ClipKnotCore that needs no macOS framework, from the same source files as the
// app, for Linux and WebAssembly. `Sources/ClipKnotCore` is a symbolic link.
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
            // Parked secrets need the Keychain and the database.
            exclude: ["Secrets/SecretParker.swift", "Secrets/SecretVault.swift"],
            sources: [
                "SafePaste",
                "Secrets",
                "Snippets/AssignedValueScanner.swift",
                "Snippets/SnippetAnonymizer.swift",
                "Snippets/SwallowedQuoteRemainder.swift",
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
