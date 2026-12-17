import Foundation

@testable import ClipKnotCore

/// The result of a recognition with the real Vision framework, as a test sees it: either the
/// lines, right or wrong, or a Mac whose Neural Engine could not run the model. Every other
/// failure is thrown, so it still fails the test. See docs/ci-runner.md.
enum VisionReading {
    case lines([String])
    case neuralEngineUnavailable(any Error)

    init(of image: PasteboardImage, with recognizer: some TextRecognizing) throws {
        do {
            self = .lines(try recognizer.recognizeLines(in: image))
        } catch {
            guard Self.isNeuralEngineFailure(error) else { throw error }
            self = .neuralEngineUnavailable(error)
        }
    }

    /// The error enum is private to Vision, so its domain and the name of the case identify it.
    private static func isNeuralEngineFailure(_ error: any Error) -> Bool {
        guard (error as NSError).domain == "TextRecognition.CRImageReaderError" else {
            return false
        }
        let name = String(describing: error)
        return name.hasPrefix("e5rtError(") || name == "unknownError"
    }
}

/// Lets one process at a time use Vision. Test processes of one user share a cache of models
/// compiled for the Neural Engine. When it is empty and several processes fill it at once, Vision
/// fails in most of them, and a retry in the same process usually fails too.
final class VisionTestLock: Sendable {
    private let descriptor: Int32

    private init(descriptor: Int32) { self.descriptor = descriptor }

    /// Returns nil when the lock is still taken after `timeout`. The system frees the lock of a
    /// process that crashes.
    static func acquire(
        path: String = defaultPath, timeout: Duration = .seconds(300)
    ) async throws -> VisionTestLock? {
        let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let deadline = ContinuousClock.now + timeout
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard ContinuousClock.now < deadline else {
                close(descriptor)
                return nil
            }
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                close(descriptor)
                throw error
            }
        }
        return VisionTestLock(descriptor: descriptor)
    }

    func release() { close(descriptor) }

    /// In the temporary directory of the user, whatever `TMPDIR` says: all runners on one Mac
    /// have to find the same file.
    private static var defaultPath: String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        let bytes = buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:))
        let directory =
            length > 0 ? String(decoding: bytes, as: UTF8.self) : NSTemporaryDirectory()
        return directory + "clipknot-vision-tests.lock"
    }
}
