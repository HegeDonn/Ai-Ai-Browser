import Foundation
import AppKit
import Darwin

// Entry point for `Ai-Ai Browser.app/Contents/MacOS/aiai-mcp`.
// Speaks MCP JSON-RPC 2.0 over stdio and forwards `tools/call` to the running
// Ai-Ai Browser instance over its user-only Unix domain socket.

signal(SIGPIPE, SIG_IGN)

enum FramingMode {
    case lineDelimited
    case contentLength
}

final class StdioTransport {
    private var buffer = Data()
    private let writeLock = NSLock()
    private(set) var mode: FramingMode = .lineDelimited

    func readMessage() -> Data? {
        while true {
            // Skip leading CR/LF whitespace between messages when looking for headers.
            if let nlIndex = buffer.firstIndex(of: 0x0A) {
                var firstLine = buffer.subdata(in: 0..<nlIndex)
                if firstLine.last == 0x0D { firstLine.removeLast() }

                if firstLine.isEmpty {
                    buffer.removeSubrange(0...nlIndex)
                    continue
                }

                if let headerStr = String(data: firstLine, encoding: .utf8),
                   headerStr.lowercased().hasPrefix("content-length:") {
                    mode = .contentLength
                    guard let headerEnd = findHeaderBoundary() else {
                        if !fillBuffer() { return nil }
                        continue
                    }
                    let headerData = buffer.subdata(in: 0..<headerEnd.headerBytes)
                    let headerText = String(data: headerData, encoding: .utf8) ?? ""
                    guard let length = parseContentLength(headerText), length >= 0, length <= 64 * 1024 * 1024 else {
                        return nil
                    }
                    let totalNeeded = headerEnd.bodyOffset + length
                    while buffer.count < totalNeeded {
                        if !fillBuffer() { return nil }
                    }
                    let body = buffer.subdata(in: headerEnd.bodyOffset..<totalNeeded)
                    buffer.removeSubrange(0..<totalNeeded)
                    return body
                } else {
                    mode = .lineDelimited
                    buffer.removeSubrange(0...nlIndex)
                    return firstLine
                }
            }

            if !fillBuffer() {
                if buffer.isEmpty { return nil }
                let rest = buffer
                buffer.removeAll()
                return rest
            }
        }
    }

    func sendMessage(_ jsonObject: Any) {
        guard JSONSerialization.isValidJSONObject(jsonObject),
              let data = try? JSONSerialization.data(withJSONObject: jsonObject, options: []) else {
            return
        }
        sendRawJSON(data)
    }

    func sendRawJSON(_ data: Data) {
        writeLock.lock()
        defer { writeLock.unlock() }

        var out = Data()
        switch mode {
        case .lineDelimited:
            out.append(data)
            out.append(0x0A)
        case .contentLength:
            let header = "Content-Length: \(data.count)\r\n\r\n"
            out.append(Data(header.utf8))
            out.append(data)
        }

        out.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < out.count {
                let n = Darwin.write(STDOUT_FILENO, base.advanced(by: written), out.count - written)
                if n <= 0 {
                    if errno == EINTR { continue }
                    break
                }
                written += n
            }
        }
    }

    private func fillBuffer() -> Bool {
        var chunk = [UInt8](repeating: 0, count: 16_384)
        let n = Darwin.read(STDIN_FILENO, &chunk, chunk.count)
        if n < 0 {
            if errno == EINTR { return fillBuffer() }
            return false
        }
        if n == 0 { return false }
        buffer.append(chunk, count: n)
        return true
    }

    private func findHeaderBoundary() -> (headerBytes: Int, bodyOffset: Int)? {
        let crlf2 = Data([0x0D, 0x0A, 0x0D, 0x0A])
        if let r = buffer.range(of: crlf2) {
            return (r.lowerBound, r.upperBound)
        }
        let lf2 = Data([0x0A, 0x0A])
        if let r = buffer.range(of: lf2) {
            return (r.lowerBound, r.upperBound)
        }
        return nil
    }

    private func parseContentLength(_ headerBlock: String) -> Int? {
        for line in headerBlock.components(separatedBy: CharacterSet.newlines) {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                return Int(parts[1].trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }
}

private func resolveAppBundlePath() -> String? {
    // 1. Sibling inside `<Anything>/Ai-Ai Browser.app/Contents/MacOS/aiai-mcp`
    let execURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let macosDir = execURL.deletingLastPathComponent()
    let contentsDir = macosDir.deletingLastPathComponent()
    let appDir = contentsDir.deletingLastPathComponent()
    if appDir.pathExtension == "app",
       FileManager.default.fileExists(atPath: appDir.appendingPathComponent("Contents/Info.plist").path) {
        return appDir.path
    }

    // 2. Standard install locations
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let candidates = [
        "/Applications/Ai-Ai Browser.app",
        (home as NSString).appendingPathComponent("Applications/Ai-Ai Browser.app"),
        (home as NSString).appendingPathComponent("Library/Caches/aiai-build/Ai-Ai Browser.app")
    ]
    return candidates.first { FileManager.default.fileExists(atPath: $0) }
}

private func isBrowserRunning() -> Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: "com.aiai-browser.app").isEmpty
}

private func isMCPTurnedOffInPrefs() -> Bool {
    if let val = CFPreferencesCopyAppValue("mcpAccessMode" as CFString, "com.aiai-browser.app" as CFString) as? String {
        return val == "off"
    }
    return false
}

private struct ConnectError: Error {
    let message: String
}

private func connectOrLaunchBrowser() -> Result<Int32, ConnectError> {
    let existing = MCPSocket.connectClient()
    if existing >= 0 { return .success(existing) }

    if isBrowserRunning() {
        // Give a freshly-launching instance up to 1.5s before concluding MCP is Off.
        for _ in 0..<15 {
            usleep(100_000)
            let fd = MCPSocket.connectClient()
            if fd >= 0 { return .success(fd) }
        }
        return .failure(ConnectError(message: "MCP access is turned Off in Ai-Ai Browser (/settings). Type /mcp in Ai-Ai Browser's address bar to enable agent control."))
    }

    if isMCPTurnedOffInPrefs() {
        return .failure(ConnectError(message: "MCP access is turned Off in Ai-Ai Browser (/settings). Open Ai-Ai Browser and type /mcp to enable it."))
    }

    guard let appPath = resolveAppBundlePath() else {
        return .failure(ConnectError(message: "Could not find 'Ai-Ai Browser.app'. Drag Ai-Ai Browser.app to /Applications first."))
    }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    proc.arguments = ["-a", appPath]
    do {
        try proc.run()
        proc.waitUntilExit()
    } catch {
        return .failure(ConnectError(message: "Failed to launch Ai-Ai Browser: \(error.localizedDescription)"))
    }

    // Wait up to 8 seconds for the browser to finish starting its Unix socket.
    for _ in 0..<80 {
        usleep(100_000)
        let fd = MCPSocket.connectClient()
        if fd >= 0 { return .success(fd) }
    }

    if isMCPTurnedOffInPrefs() {
        return .failure(ConnectError(message: "Ai-Ai Browser launched, but MCP access is turned Off in /settings. Type /mcp in the address bar to enable it."))
    }
    return .failure(ConnectError(message: "Timed out waiting for Ai-Ai Browser's MCP socket at \(MCPSocket.path)."))
}

private func toolErrorResponse(id: Any, message: String) -> [String: Any] {
    [
        "jsonrpc": "2.0",
        "id": id,
        "result": [
            "content": [["type": "text", "text": message]],
            "isError": true
        ]
    ]
}

/// Zero-token background companion listener (`aiai-mcp --wait-chat`).
/// Sleeps on the Unix socket until the user sends a message in Ai-Ai Browser's
/// `/antigravity` or `/claude` chat drawer, prints the JSON payload, and exits 0.
private func runWaitChatMode(args: [String]) -> Never {
    var assistant = "antigravity"
    if let idx = args.firstIndex(of: "--assistant"), idx + 1 < args.count {
        assistant = args[idx + 1].lowercased()
    }

    while true {
        let fd = MCPSocket.connectClient()
        if fd < 0 {
            sleep(1)
            continue
        }

        let request: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": [
                "name": "wait_for_browser_chat",
                "arguments": [
                    "assistant": assistant,
                    "timeout_seconds": 3600
                ]
            ]
        ]

        guard MCPSocket.writeFrame(fd, jsonObject: request) else {
            Darwin.close(fd)
            sleep(1)
            continue
        }

        let reader = SocketLineReader(fd: fd)
        guard let line = reader.readLine(), !line.isEmpty else {
            Darwin.close(fd)
            sleep(1)
            continue
        }
        Darwin.close(fd)

        if let rpc = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
           let result = rpc["result"] as? [String: Any],
           let content = result["content"] as? [[String: Any]],
           let text = content.first?["text"] as? String,
           let textData = text.data(using: .utf8),
           let inner = (try? JSONSerialization.jsonObject(with: textData)) as? [String: Any],
           (inner["has_message"] as? Bool) == true {
            print(text)
            fflush(stdout)
            exit(0)
        }

        usleep(300_000)
    }
}

if CommandLine.arguments.contains("--wait-chat") {
    runWaitChatMode(args: CommandLine.arguments)
}

let transport = StdioTransport()
let inflight = DispatchGroup()

while let msgData = transport.readMessage() {
    if msgData.isEmpty { continue }
    guard let json = (try? JSONSerialization.jsonObject(with: msgData)) as? [String: Any] else {
        continue
    }
    // Notifications have no "id" — never emit a response for them.
    guard let id = json["id"] else { continue }
    let method = (json["method"] as? String) ?? ""
    let params = (json["params"] as? [String: Any]) ?? [:]

    switch method {
    case "initialize":
        let clientVer = params["protocolVersion"] as? String
        transport.sendMessage([
            "jsonrpc": "2.0",
            "id": id,
            "result": MCPCatalog.initializeResult(clientVersion: clientVer)
        ])

    case "ping":
        transport.sendMessage(["jsonrpc": "2.0", "id": id, "result": [String: Any]()])

    case "resources/list":
        transport.sendMessage(["jsonrpc": "2.0", "id": id, "result": ["resources": [[String: Any]]()]])

    case "prompts/list":
        transport.sendMessage(["jsonrpc": "2.0", "id": id, "result": ["prompts": [[String: Any]]()]])

    case "tools/list":
        transport.sendMessage(["jsonrpc": "2.0", "id": id, "result": ["tools": MCPCatalog.tools]])

    case "tools/call":
        inflight.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { inflight.leave() }
            switch connectOrLaunchBrowser() {
            case .failure(let err):
                transport.sendMessage(toolErrorResponse(id: id, message: err.message))
            case .success(let fd):
                defer { Darwin.close(fd) }
                guard MCPSocket.writeRawLine(fd, data: msgData) else {
                    transport.sendMessage(toolErrorResponse(id: id, message: "Failed to send request to Ai-Ai Browser."))
                    return
                }
                let reader = SocketLineReader(fd: fd)
                guard let replyLine = reader.readLine(), !replyLine.isEmpty else {
                    transport.sendMessage(toolErrorResponse(id: id, message: "Connection to Ai-Ai Browser closed before reply."))
                    return
                }
                transport.sendRawJSON(replyLine)
            }
        }

    default:
        transport.sendMessage([
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": -32601,
                "message": "Method not found: \(method)"
            ]
        ])
    }
}

inflight.wait()
