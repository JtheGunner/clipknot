import ClipKnotCore
import Foundation

/// Created on first use: as a WebAssembly library, `main` never runs. Both hosts call from one thread.
enum Engine {
    nonisolated(unsafe) static let service = SafePasteService()
}

#if os(WASI)
    // A library for JavaScript: the host writes a request into memory from `safe_paste_alloc` and
    // reads the answer from the address and length `safe_paste_call` packs into one number.
    @_expose(wasm, "safe_paste_alloc")
    @_cdecl("safe_paste_alloc")
    func allocate(_ count: Int32) -> UnsafeMutableRawPointer {
        .allocate(byteCount: max(Int(count), 1), alignment: 8)
    }

    @_expose(wasm, "safe_paste_free")
    @_cdecl("safe_paste_free")
    func release(_ pointer: UnsafeMutableRawPointer) {
        pointer.deallocate()
    }

    @_expose(wasm, "safe_paste_call")
    @_cdecl("safe_paste_call")
    func call(_ request: UnsafeMutableRawPointer, _ count: Int32) -> UInt64 {
        let answer = Engine.service.answer(Data(bytes: request, count: Int(count)))
        let copy = UnsafeMutableRawPointer.allocate(byteCount: max(answer.count, 1), alignment: 8)
        answer.copyBytes(to: copy.assumingMemoryBound(to: UInt8.self), count: answer.count)
        return UInt64(UInt(bitPattern: copy)) << 32 | UInt64(answer.count)
    }
#else
    // One JSON request per line on standard input, one answer per line on standard output.
    while let line = readLine(strippingNewline: true) {
        guard !line.isEmpty else { continue }
        FileHandle.standardOutput.write(Engine.service.answer(Data(line.utf8)) + Data("\n".utf8))
    }
#endif
