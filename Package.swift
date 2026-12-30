// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClipKnot",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ClipKnotCore", targets: ["ClipKnotCore"]),
        .executable(name: "ClipKnot", targets: ["ClipKnot"]),
        .executable(name: "clipknot-cli", targets: ["ClipKnotCLI"]),
        .executable(name: "clipknot-eval", targets: ["ClipKnotEval"]),
        .executable(name: "pasteboard-probe", targets: ["PasteboardProbe"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sqlcipher/SQLCipher.swift", exact: "4.19.0")
    ],
    targets: [
        .target(
            name: "ClipKnotCore",
            dependencies: [
                "ClipKnotWire",
                .product(name: "SQLCipher", package: "SQLCipher.swift"),
            ]),
        .target(name: "ClipKnotWire"),
        .target(name: "ClipKnotCommandLine", dependencies: ["ClipKnotWire"]),
        .executableTarget(name: "ClipKnotCLI", dependencies: ["ClipKnotCommandLine"]),
        .target(name: "ClipKnotUI", dependencies: ["ClipKnotCore"]),
        .executableTarget(
            name: "ClipKnot", dependencies: ["ClipKnotCore", "ClipKnotUI", "ClipKnotWire"]),
        .executableTarget(name: "ClipKnotEval", dependencies: ["ClipKnotCore"]),
        .executableTarget(name: "PasteboardProbe"),
        .target(name: "ClipKnotWorkCounter", path: "Tests/ClipKnotWorkCounter"),
        .target(
            name: "ClipKnotTestExit",
            dependencies: [.product(name: "SQLCipher", package: "SQLCipher.swift")],
            path: "Tests/ClipKnotTestExit"),
        .testTarget(
            name: "ClipKnotCoreTests",
            dependencies: ["ClipKnotCore", "ClipKnotWorkCounter"]),
        .testTarget(name: "ClipKnotWireTests", dependencies: ["ClipKnotWire"]),
        .testTarget(
            name: "ClipKnotCommandLineTests",
            dependencies: ["ClipKnotCommandLine", "ClipKnotWire"]),
        .testTarget(
            name: "ClipKnotUITests",
            dependencies: ["ClipKnotUI", "ClipKnotCore", "ClipKnotTestExit"]),
    ]
)
