import Testing

/// Holds the suites that read which SwiftUI field has the focus, so that they run one after another.
/// SwiftUI moves the focus for the whole process: two windows of parallel tests take it from each
/// other.
@Suite(.serialized) enum KeyboardFocusTests {}
