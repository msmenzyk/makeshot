import Foundation

/// `SuperShot --mcp`: a stdio MCP server for Claude Code, Codex and other agents.
/// It does not capture anything itself; it forwards each tool call to the running app over the agent socket.
enum MCPServer {
    static let tools: [[String: Any]] = [
        tool("capture_screen", "Take a screenshot of a whole display. Returns the image and the saved file path.",
             ["display": ["type": "integer", "description": "Display number, 1 is the main display. Default 1."]]),
        tool("capture_window", "Take a screenshot of the largest visible window of an app, such as Chrome, Safari or Simulator.",
             ["app": ["type": "string", "description": "App name or bundle ID, or part of it."]], required: ["app"]),
        tool("select_area", "Ask the user to select an area of the screen and return that screenshot. Waits for the user.", [:]),
        tool("latest_capture", "Return the user's most recent SuperShot screenshot.", [:]),
        tool("list_windows", "List visible windows as 'App — Title', to find a name for capture_window.", [:]),
    ]

    private static func tool(_ name: String, _ description: String, _ props: [String: Any],
                             required: [String] = []) -> [String: Any] {
        ["name": name, "description": description,
         "inputSchema": ["type": "object", "properties": props, "required": required]]
    }

    static func run() -> Never {
        while let line = readLine(strippingNewline: true) {
            guard let data = line.data(using: .utf8),
                  let msg = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            guard let id = msg["id"] else { continue } // notifications need no answer
            let method = msg["method"] as? String ?? ""
            let params = msg["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                let version = params["protocolVersion"] as? String ?? "2025-06-18"
                reply(id, result: ["protocolVersion": version, "capabilities": ["tools": [:]],
                                   "serverInfo": ["name": "supershot", "version": "0.1.0"]])
            case "ping":
                reply(id, result: [:])
            case "tools/list":
                reply(id, result: ["tools": tools])
            case "tools/call":
                let name = params["name"] as? String ?? ""
                var req = params["arguments"] as? [String: Any] ?? [:]
                req["tool"] = name
                reply(id, result: toolResult(ask(req)))
            default:
                send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
            }
        }
        exit(0)
    }

    static func toolResult(_ r: [String: Any]) -> [String: Any] {
        guard r["ok"] as? Bool == true else {
            return ["content": [["type": "text", "text": r["error"] as? String ?? "SuperShot did not answer."]], "isError": true]
        }
        var content: [[String: Any]] = []
        if let b64 = r["png_base64"] as? String, !b64.isEmpty {
            content.append(["type": "image", "data": b64, "mimeType": "image/png"])
        }
        if let path = r["path"] as? String { content.append(["type": "text", "text": "Saved to \(path)"]) }
        if let text = r["text"] as? String { content.append(["type": "text", "text": text]) }
        return ["content": content]
    }

    private static func reply(_ id: Any, result: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func send(_ obj: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }

    /// Sends one request to the app and waits for the answer; starts SuperShot when it is not running.
    static func ask(_ req: [String: Any]) -> [String: Any] {
        if let r = connectAndAsk(req) { return r }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-g", "-b", "dev.mtl.supershot"]
        try? open.run()
        open.waitUntilExit()
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            if let r = connectAndAsk(req) { return r }
        }
        return ["ok": false, "error": "SuperShot is not running, or agent access is off (SuperShot → Settings → General → Allow AI agents)."]
    }

    private static func connectAndAsk(_ req: [String: Any]) -> [String: Any]? {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return nil }
        defer { close(s) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SuperShot/agent.sock").path
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            path.utf8CString.withUnsafeBytes { buf.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0.prefix(buf.count))) }
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        guard withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, size) } }) == 0,
              var out = try? JSONSerialization.data(withJSONObject: req) else { return nil }
        out.append(0x0A)
        _ = out.withUnsafeBytes { write(s, $0.baseAddress!, $0.count) }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(s, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
