import Foundation
import Testing

@testable import ClipKnotCore

/// Volumes without access rights, as on most USB sticks. They cannot move a file without replacing
/// another, so an export takes a different way there. Uses a small disk image of its own.
@Suite(.serialized) struct ExportVolumeTests {
    private func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments + ["-quiet"]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "hdiutil \(arguments)")
    }

    private func withVolume(_ format: String, _ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipknot-volume-\(UUID().uuidString)")
        let volume = directory.appendingPathComponent("volume")
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
        // Not recursive: were the volume still mounted, nothing on it is touched.
        defer {
            unlink(directory.appendingPathComponent("image.dmg").path)
            rmdir(volume.path)
            rmdir(directory.path)
        }
        let image = directory.appendingPathComponent("image.dmg").path
        try hdiutil("create", "-size", "40m", "-fs", format, "-volname", "CLIPKNOT", image)
        try hdiutil("attach", image, "-nobrowse", "-mountpoint", volume.path)
        defer { try? hdiutil("detach", volume.path, "-force") }
        try body(volume)
    }

    @Test(arguments: ["ExFAT", "MS-DOS FAT32"])
    func everyExportWorksOnAVolumeWithoutAccessRights(_ format: String) throws {
        let temp = try TemporaryDatabase()
        defer { temp.remove() }
        let exporter = DataExporter(database: try temp.open())
        let document = MarkdownDocument(
            fileName: "day.md", text: "# new", entryCount: 1, withheldSecrets: 0)

        try withVolume(format) { volume in
            let folder = volume.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)

            let files = try (1...2).map { _ in try MarkdownExporter.write(document, to: folder) }
            let exports = try ExportVariant.allCases.map { try exporter.export($0, to: folder).url }

            #expect(files.map(\.lastPathComponent) == ["day.md", "day-2.md"])
            for file in files {
                #expect(try String(contentsOf: file, encoding: .utf8) == "# new")
            }
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(Set(names) == Set((files + exports).map(\.lastPathComponent)))
        }
    }
}
