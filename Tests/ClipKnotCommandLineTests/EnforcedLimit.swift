/// Wall-clock limit in seconds for a measured duration. Only release builds enforce it: in the
/// parallel debug run a test can wait minutes for a free thread (see "Stalls in the debug test run"
/// in `docs/ci-runner.md`), so debug builds get a whole day.
func enforcedLimit(_ seconds: Double) -> Double {
    #if DEBUG
        86_400
    #else
        seconds
    #endif
}
