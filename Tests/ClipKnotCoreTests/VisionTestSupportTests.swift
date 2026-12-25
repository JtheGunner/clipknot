import Foundation
import Testing

@testable import ClipKnotCore

/// Stands in for the private error enum of Vision: same domain, same description.
private struct VisionInternalError: CustomNSError, CustomStringConvertible {
    static let errorDomain = "TextRecognition.CRImageReaderError"
    let description: String
}

private struct FixedRecognizer: TextRecognizing {
    let result: Result<[String], any Error>

    func recognizeLines(in image: PasteboardImage) throws -> [String] { try result.get() }
}

@Suite struct VisionReadingTests {
    private let image = PasteboardImage(data: Data(), format: .png)

    private func read(_ result: Result<[String], any Error>) throws -> VisionReading {
        try VisionReading(of: image, with: FixedRecognizer(result: result))
    }

    @Test(arguments: [
        "e5rtError(\"e5rt_execution_stream_operation_create call failed\", 13)", "unknownError",
    ])
    func aNeuralEngineFailureIsReportedAsUnavailable(description: String) throws {
        let reading = try read(.failure(VisionInternalError(description: description)))

        guard case .neuralEngineUnavailable = reading else {
            Issue.record("expected the failure to be recognised, got \(reading)")
            return
        }
    }

    @Test(arguments: [["Invoice 4712"], []])
    func wrongOrMissingTextIsHandedToTheTest(lines: [String]) throws {
        guard case .lines(let read) = try read(.success(lines)) else {
            Issue.record("expected the lines")
            return
        }
        #expect(read == lines)
    }

    /// Other cases of the same enum point to a request or an image that our code got wrong.
    @Test(arguments: ["unsupportedConfiguration", "unsupportedImage", "missingModel"])
    func otherVisionFailuresAreThrown(description: String) {
        #expect(throws: VisionInternalError.self) {
            _ = try read(.failure(VisionInternalError(description: description)))
        }
    }

    @Test func failuresOfOurOwnCodeAreThrown() {
        #expect(throws: ImageTooLarge.self) { _ = try read(.failure(ImageTooLarge())) }
    }

    @Test func theSameNameFromAnotherDomainIsThrown() {
        enum OtherError: Error { case unknownError }

        #expect(throws: OtherError.self) { _ = try read(.failure(OtherError.unknownError)) }
    }
}

@Suite struct VisionTestLockTests {
    private let path = NSTemporaryDirectory() + "vision-lock-\(UUID().uuidString)"

    @Test func aSecondHolderWaitsUntilTheLockIsReleased() async throws {
        defer { unlink(path) }
        let first = try #require(try await VisionTestLock.acquire(path: path, timeout: .zero))

        let refused = try await VisionTestLock.acquire(path: path, timeout: .milliseconds(50))
        #expect(refused == nil)

        async let waiting = VisionTestLock.acquire(path: path, timeout: .seconds(60))
        first.release()
        let second = try #require(try await waiting)
        second.release()
    }

    @Test func aPathThatCannotBeOpenedThrows() async {
        await #expect(throws: POSIXError.self) {
            _ = try await VisionTestLock.acquire(path: "/nonexistent/lock", timeout: .zero)
        }
    }
}
