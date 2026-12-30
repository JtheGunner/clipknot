import Testing

@testable import ClipKnotCore

@Suite struct RelaunchCommandTests {
    private let script =
        #"pid=$1; shift; while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open "$@""#

    @Test func aShellRunsTheCommand() {
        #expect(RelaunchCommand.executablePath == "/bin/sh")
    }

    @Test func aNormalRunOpensTheAppAfterTheProcessEnded() {
        let arguments = RelaunchCommand.arguments(
            processID: 42, bundlePath: "/Applications/ClipKnot.app",
            environment: ["HOME": "/Users/someone"])
        #expect(arguments == ["-c", script, "sh", "42", "-n", "/Applications/ClipKnot.app"])
    }

    @Test func aSandboxRunPassesItsDirectoryOn() {
        let arguments = RelaunchCommand.arguments(
            processID: 42, bundlePath: "/tmp/Sandbox App.app",
            environment: [Sandbox.environmentKey: "/tmp/sand box"])
        #expect(
            arguments == [
                "-c", script, "sh", "42", "-n", "--env", "CLIPKNOT_SANDBOX_DIR=/tmp/sand box",
                "/tmp/Sandbox App.app",
            ])
    }
}
