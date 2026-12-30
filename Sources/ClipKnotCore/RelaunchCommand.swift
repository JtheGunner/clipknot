/// The helper command that starts the app anew once the running instance has exited. This only
/// builds the command; the app starts the process.
public enum RelaunchCommand {
    public static let executablePath = "/bin/sh"

    /// Waits for the process `$1` to end, then passes the other arguments to `open`.
    private static let script =
        #"pid=$1; shift; while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open "$@""#

    /// A sandbox run passes its data directory on, or the new instance would open the real
    /// database.
    public static func arguments(
        processID: Int32, bundlePath: String, environment: [String: String]
    ) -> [String] {
        var openArguments = ["-n"]
        if let directory = environment[Sandbox.environmentKey] {
            openArguments += ["--env", "\(Sandbox.environmentKey)=\(directory)"]
        }
        openArguments.append(bundlePath)
        return ["-c", script, "sh", String(processID)] + openArguments
    }
}
