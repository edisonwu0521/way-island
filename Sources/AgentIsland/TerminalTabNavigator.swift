import AgentIslandCore
import AppKit
import Darwin
import Foundation

/// Strictly read-only navigator that focuses an already-open Terminal.app or iTerm2 tab
/// running a target CLI coding agent (`claude`, `codex`, `agy`, `codebuddy`) without hooks.
/// Uses `ps` + `lsof` cwd inspection and passes validated `/dev/ttysNNN` paths via `argv`.
enum TerminalTabNavigator {
    enum FocusResult: Equatable, Sendable {
        case focused
        case ambiguous(Int)
        case notFound
    }

    private static let queue = DispatchQueue(label: "\(AppConstants.subsystem).termnav", qos: .userInitiated)

    static func focusLiveTab(
        processHint: String,
        workspacePath: String?,
        sessionId: String?,
        completion: @escaping @Sendable (FocusResult) -> Void
    ) {
        queue.async {
            let resolution = findMatchingResolution(processHint: processHint, workspacePath: workspacePath, sessionId: sessionId)
            let ttys: [String]
            switch resolution {
            case .none:
                DispatchQueue.main.async { completion(.notFound) }
                return
            case .ambiguousDirectory(let candidates):
                DispatchQueue.main.async { completion(.ambiguous(candidates.count)) }
                return
            case .uniqueDirectory(let tty):
                ttys = [tty]
            case .exactSession(let matches):
                ttys = matches
            }

            let itermRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.googlecode.iterm2").isEmpty
            let terminalRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal").isEmpty

            for tty in ttys where TerminalProcessMatcher.isSafeTTYDevice(tty) {
                if itermRunning && focusITermTab(tty: tty) {
                    DispatchQueue.main.async { completion(.focused) }
                    return
                }
                if terminalRunning && focusTerminalAppTab(tty: tty) {
                    DispatchQueue.main.async { completion(.focused) }
                    return
                }
            }
            DispatchQueue.main.async { completion(.notFound) }
        }
    }

    private static func findMatchingResolution(processHint: String, workspacePath: String?, sessionId: String?) -> TerminalProcessMatcher.TerminalMatchResolution {
        let ps = NativeProbeHelpers.runProcessSync(
            executable: "/bin/ps",
            arguments: ["-eo", "pid,tty,args"],
            timeout: 2.0
        )
        guard ps.exitCode == 0, let psText = String(data: ps.stdout, encoding: .utf8) else {
            return .none
        }
        let entries = TerminalProcessMatcher.parseProcesses(psOutput: psText, processHint: processHint)
        guard !entries.isEmpty else { return .none }

        let cappedEntries = Array(entries.prefix(64))
        let pidList = cappedEntries.map { String($0.pid) }.joined(separator: ",")
        let lsof = NativeProbeHelpers.runProcessSync(
            executable: "/usr/sbin/lsof",
            arguments: ["-a", "-p", pidList, "-d", "cwd", "-Fn"],
            timeout: 2.0
        )
        let lsofText = (lsof.exitCode == 0 ? String(data: lsof.stdout, encoding: .utf8) : nil) ?? ""

        // Read exact NUL-delimited argv via KERN_PROCARGS2 so paths with spaces and quoted prompts are lossless.
        var argvByPid: [Int32: [String]] = [:]
        for entry in cappedEntries {
            if let argv = readProcessArgv(pid: entry.pid) {
                argvByPid[entry.pid] = argv
            }
        }

        return TerminalProcessMatcher.resolveMatchingTTYs(
            psOutput: psText,
            lsofOutput: lsofText,
            processHint: processHint,
            workspacePath: workspacePath,
            sessionId: sessionId,
            argvByPid: argvByPid
        )
    }

    private static func readProcessArgv(pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: Int = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0, size <= 4 * 1024 * 1024 else {
            return nil
        }
        var buffer = Data(count: size)
        let rc = buffer.withUnsafeMutableBytes { rawBuf -> Int32 in
            guard let base = rawBuf.baseAddress else { return -1 }
            return sysctl(&mib, u_int(mib.count), base, &size, nil, 0)
        }
        guard rc == 0, size > 0 else { return nil }
        if size < buffer.count {
            buffer.removeSubrange(size..<buffer.count)
        }
        return TerminalProcessMatcher.parseProcArgs2(buffer)
    }

    private static func focusITermTab(tty: String) -> Bool {
        let script = """
        on run argv
            set targetTTY to item 1 of argv
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            try
                                if (tty of s) is targetTTY then
                                    select t
                                    select s
                                    set index of w to 1
                                    activate
                                    return "OK"
                                end if
                            end try
                        end repeat
                    end repeat
                end repeat
            end tell
            return "MISS"
        end run
        """
        let res = NativeProbeHelpers.runProcessSync(
            executable: "/usr/bin/osascript",
            arguments: ["-e", script, tty],
            timeout: 2.5
        )
        return res.exitCode == 0 && (String(data: res.stdout, encoding: .utf8)?.contains("OK") == true)
    }

    private static func focusTerminalAppTab(tty: String) -> Bool {
        let script = """
        on run argv
            set targetTTY to item 1 of argv
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        try
                            if (tty of t) is targetTTY then
                                set selected tab of w to t
                                set index of w to 1
                                activate
                                return "OK"
                            end if
                        end try
                    end repeat
                end repeat
            end tell
            return "MISS"
        end run
        """
        let res = NativeProbeHelpers.runProcessSync(
            executable: "/usr/bin/osascript",
            arguments: ["-e", script, tty],
            timeout: 2.5
        )
        return res.exitCode == 0 && (String(data: res.stdout, encoding: .utf8)?.contains("OK") == true)
    }
}
