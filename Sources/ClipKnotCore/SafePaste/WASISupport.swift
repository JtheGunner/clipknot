#if os(WASI)
    import Foundation

    /// WASI's C library has no `memmem`; the secret detector uses it to skip rules quickly.
    func memmem(
        _ text: UnsafeRawPointer, _ textCount: Int, _ needle: UnsafeRawPointer, _ needleCount: Int
    ) -> UnsafeRawPointer? {
        guard needleCount > 0 else { return text }
        guard needleCount <= textCount else { return nil }
        let first = Int32(needle.load(as: UInt8.self))
        var cursor = text
        var left = textCount - needleCount + 1
        while left > 0, let hit = memchr(cursor, first, left) {
            let hit = UnsafeRawPointer(hit)
            if memcmp(hit, needle, needleCount) == 0 { return hit }
            left -= hit - cursor + 1
            cursor = hit + 1
        }
        return nil
    }
#endif
