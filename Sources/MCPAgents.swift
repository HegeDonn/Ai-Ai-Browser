import Foundation
import Darwin

/// Who is on the other end of an MCP socket connection.
///
/// `aiai-mcp` opens a fresh socket connection per tool call but lives for the
/// whole agent session, so its PID is the agent's identity. The human-readable
/// name comes from the process that launched it (claude, Claude, Antigravity…),
/// read by the browser from the kernel, never from anything the client says.
struct MCPAgentIdentity: Equatable {
    let proxyPID: pid_t
    /// Kernel start time of the proxy: PID + start time can never be reused.
    let started: Double
    /// Display only. Looked up from the parent process, so it must never
    /// decide which session an agent gets (a flaky lookup would wipe its state).
    let name: String
    let path: String

    static func == (a: MCPAgentIdentity, b: MCPAgentIdentity) -> Bool {
        a.proxyPID == b.proxyPID && a.started == b.started
    }
}

/// Per-agent permission state. Lives only while the agent keeps working:
/// it ends when the agent goes idle for `MCPAgentSession.idleLimit`.
final class MCPAgentSession {
    static let idleLimit: TimeInterval = 15 * 60

    let identity: MCPAgentIdentity
    /// Remembered sites this agent may use without asking ("Allow session").
    var allowedSites = Set<String>()
    /// Remembered sites whose content this agent has read since its last
    /// approved crossing. While non-empty, acting on any other site asks first.
    var privateSources: [String] = []
    /// Site of the agent's most recent action, shown as "coming from" in prompts.
    var lastSite: String?
    var lastSeen = Date()

    init(identity: MCPAgentIdentity) {
        self.identity = identity
    }
}

enum MCPPeer {
    /// Identify the peer of an accepted socket. Returns nil (connection must be
    /// rejected) unless it is this user's bundled-protocol `aiai-mcp` proxy.
    static func identify(fd: Int32) -> MCPAgentIdentity? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return nil }

        var pid: pid_t = 0
        var len = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &len) == 0, pid > 0,
              let proxyPath = executablePath(pid),
              (proxyPath as NSString).lastPathComponent == "aiai-mcp",
              let started = startTime(pid) else { return nil }

        // Walk up past shells to the app that started the proxy.
        var name = "Unknown app"
        var path = ""
        var current = parentPID(pid)
        for _ in 0..<6 {
            guard let p = current, p > 1, let exe = executablePath(p) else { break }
            path = exe
            let base = (exe as NSString).lastPathComponent.lowercased()
            if shells.contains(base) || base == "login" {
                current = parentPID(p)
                continue
            }
            if runtimes.contains(where: { base.hasPrefix($0) }),
               let script = scriptArgument(p) {
                name = "\((script as NSString).lastPathComponent) (\(base))"
            } else {
                name = displayName(exe)
            }
            break
        }
        return MCPAgentIdentity(proxyPID: pid, started: started, name: name, path: path)
    }

    private static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "tcsh", "env", "sudo"]
    private static let runtimes = ["node", "python", "bun", "deno", "ruby", "npx", "uv"]

    static func executablePath(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    private static func kinfo(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    static func startTime(_ pid: pid_t) -> Double? {
        guard let info = kinfo(pid) else { return nil }
        let t = info.kp_proc.p_starttime
        return Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000
    }

    static func parentPID(_ pid: pid_t) -> pid_t? {
        guard let info = kinfo(pid) else { return nil }
        let ppid = info.kp_eproc.e_ppid
        return ppid > 0 ? ppid : nil
    }

    /// First non-flag argument of an interpreter process (its script), via KERN_PROCARGS2.
    private static func scriptArgument(_ pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        // Layout: argc, exec path, NUL padding, argv[0..argc-1] …
        var parts: [String] = []
        var start = MemoryLayout<Int32>.size
        var i = start
        while i < size && parts.count < Int(argc) + 1 {
            if buffer[i] == 0 {
                if i > start, let s = String(bytes: buffer[start..<i], encoding: .utf8) { parts.append(s) }
                start = i + 1
            }
            i += 1
        }
        // parts[0] = exec path, parts[1] = argv[0], parts[2...] = arguments
        return parts.dropFirst(2).first(where: { !$0.hasPrefix("-") })
    }

    /// ".../Antigravity.app/Contents/..." → "Antigravity"; otherwise the binary name.
    static func displayName(_ path: String) -> String {
        // Claude Code's binary is "claude", or a versioned file such as
        // ~/.local/share/claude/versions/2.1.345.
        if (path as NSString).lastPathComponent == "claude" || path.contains("/claude/versions/") {
            return "Claude Code"
        }
        if let app = path.split(separator: "/").first(where: { $0.hasSuffix(".app") }) {
            return String(app.dropLast(4))
        }
        return (path as NSString).lastPathComponent
    }
}
