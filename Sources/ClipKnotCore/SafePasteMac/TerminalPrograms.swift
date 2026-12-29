import Darwin
import Foundation

/// One process as far as terminals are concerned.
struct TerminalProcess: Equatable, Sendable {
    let id: Int32
    let parent: Int32
    let group: Int32
    /// The process group in the foreground of its terminal.
    let foregroundGroup: Int32
    let hasTerminal: Bool
    let name: String

    var isInForeground: Bool { hasTerminal && group == foregroundGroup }
}

/// Names the programs in the foreground of the terminals of an app: `claude`, `vim`, `zsh`. An app
/// with several tabs gives those of all tabs, because which one is in front is not known.
public enum TerminalPrograms {
    /// The command lines, or the names where macOS does not tell the command line.
    public static func inForeground(of app: Int32) -> [String] {
        foreground(of: app, in: snapshot()).map { commandLine(of: $0.id) ?? $0.name }
    }

    static func foreground(of app: Int32, in processes: [TerminalProcess]) -> [TerminalProcess] {
        let children = Dictionary(grouping: processes, by: \.parent)
        func descendants(of roots: [Int32]) -> [TerminalProcess] {
            var found: [TerminalProcess] = []
            var seen = Set(roots)
            var open = roots
            while let next = open.popLast() {
                for child in children[next] ?? [] where seen.insert(child.id).inserted {
                    found.append(child)
                    open.append(child.id)
                }
            }
            return found
        }
        var result = descendants(of: [app]).filter(\.isInForeground)
        // The programs in tmux and screen belong to their server, which belongs to no terminal.
        for multiplexer in ["tmux", "screen"]
        where result.contains(where: { $0.name.lowercased().hasPrefix(multiplexer) }) {
            let servers = processes.filter {
                $0.parent == 1 && $0.name.lowercased().hasPrefix(multiplexer)
            }
            let known = Set(result.map(\.id))
            result += descendants(of: servers.map(\.id)).filter {
                $0.isInForeground && !known.contains($0.id)
            }
        }
        return result.sorted { $0.id < $1.id }
    }

    static func snapshot() -> [TerminalProcess] {
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        // The list can grow between the two calls, so there is some room.
        for _ in 0..<3 {
            var size = 0
            guard sysctl(&query, UInt32(query.count), nil, &size, nil, 0) == 0 else { return [] }
            let stride = MemoryLayout<kinfo_proc>.stride
            var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
            size = list.count * stride
            guard sysctl(&query, UInt32(query.count), &list, &size, nil, 0) == 0 else { continue }
            return list.prefix(size / stride).map(process)
        }
        return []
    }

    private static func process(_ info: kinfo_proc) -> TerminalProcess {
        var command = info.kp_proc.p_comm
        let name = withUnsafeBytes(of: &command) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return TerminalProcess(
            id: info.kp_proc.p_pid, parent: info.kp_eproc.e_ppid, group: info.kp_eproc.e_pgid,
            foregroundGroup: info.kp_eproc.e_tpgid, hasTerminal: info.kp_eproc.e_tdev != -1,
            name: name)
    }

    /// Program and arguments; macOS gives them only for processes of the same user. Never logged
    /// or stored: an argument can be a password.
    static func commandLine(of process: Int32) -> String? {
        var query: [Int32] = [CTL_KERN, KERN_PROCARGS2, process]
        var size = 0
        guard sysctl(&query, UInt32(query.count), nil, &size, nil, 0) == 0, size > 4 else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, UInt32(query.count), &bytes, &size, nil, 0) == 0 else { return nil }
        return arguments(in: bytes.prefix(size))
    }

    private static let maximumArguments = 6

    /// The layout: the number of arguments, the path of the program, zeros, the arguments, each
    /// ended by a zero, then the environment, which is not read.
    static func arguments(in bytes: ArraySlice<UInt8>) -> String? {
        guard bytes.count > 4 else { return nil }
        let count = bytes.prefix(4).enumerated().reduce(0) {
            $0 | Int($1.element) << ($1.offset * 8)
        }
        var rest = bytes.dropFirst(4)
        rest = rest.drop { $0 != 0 }.drop { $0 == 0 }
        var words: [String] = []
        while words.count < min(count, maximumArguments), !rest.isEmpty {
            words.append(String(decoding: rest.prefix { $0 != 0 }, as: UTF8.self))
            rest = rest.drop { $0 != 0 }.dropFirst()
        }
        return words.isEmpty || words[0].isEmpty ? nil : words.joined(separator: " ")
    }
}
