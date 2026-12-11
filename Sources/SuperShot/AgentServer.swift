import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Local socket that lets the MCP process (`SuperShot --mcp`) ask the running app for screenshots.
/// The app has the Screen Recording permission, so agents need none. Off unless the user turns it on.
@MainActor
final class AgentServer {
    static let shared = AgentServer()

    static var socketPath: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SuperShot/agent.sock").path
    }

    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let io = DispatchQueue(label: "dev.mtl.supershot.agent")

    var isRunning: Bool { fd >= 0 }

    func update(enabled: Bool) {
        if enabled && !isRunning { start() }
        if !enabled && isRunning { stop() }
        // A socket left behind by a crash or kill would only confuse clients.
        if !enabled { unlink(AgentServer.socketPath) }
    }

    private func start() {
        let path = AgentServer.socketPath
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        unlink(path)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let ok = withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            path.utf8CString.withUnsafeBytes { src in
                guard src.count <= buf.count else { return false }
                buf.copyMemory(from: src)
                return true
            }
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        guard ok, withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, size) } }) == 0,
              chmod(path, 0o600) == 0, listen(s, 4) == 0 else {
            close(s)
            NSLog("SuperShot: agent socket failed: \(String(cString: strerror(errno)))")
            return
        }
        fd = s
        let src = DispatchSource.makeReadSource(fileDescriptor: s, queue: io)
        src.setEventHandler { [weak self] in
            let client = accept(s, nil, nil)
            guard client >= 0 else { return }
            self?.serve(client)
        }
        src.resume()
        source = src
    }

    private func stop() {
        source?.cancel()
        source = nil
        if fd >= 0 { close(fd) }
        fd = -1
        unlink(AgentServer.socketPath)
    }

    /// One JSON request line in, one JSON response line out, then the connection closes.
    nonisolated private func serve(_ client: Int32) {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while !data.contains(0x0A) {
            let n = read(client, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
            if data.count > 64 * 1024 { break }
        }
        let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        Task { @MainActor in
            let response = await AgentServer.handle(request)
            var out = (try? JSONSerialization.data(withJSONObject: response)) ?? Data("{\"ok\":false}".utf8)
            out.append(0x0A)
            self.io.async {
                out.withUnsafeBytes { p in
                    var sent = 0
                    while sent < p.count {
                        let n = write(client, p.baseAddress! + sent, p.count - sent)
                        if n <= 0 { break }
                        sent += n
                    }
                }
                close(client)
            }
        }
    }

    // MARK: Tools

    static func handle(_ req: [String: Any]) async -> [String: Any] {
        guard Prefs.shared.agentAccess else {
            return ["ok": false, "error": "Agent access is off. Turn it on in SuperShot → Settings → General."]
        }
        switch req["tool"] as? String {
        case "capture_screen":
            let screens = NSScreen.screens
            let index = (req["display"] as? Int).map { $0 - 1 } ?? 0
            guard screens.indices.contains(index) else { return ["ok": false, "error": "No display \(index + 1)"] }
            let screen = screens[index]
            guard let img = try? await Capture.screen(screen) else { return permissionError() }
            return result(Shot(image: img, scale: screen.backingScaleFactor), what: "the screen")
        case "capture_window":
            let app = (req["app"] as? String ?? "").lowercased()
            guard let (id, name) = await findWindow(app: app) else {
                return ["ok": false, "error": "No visible window for '\(app)'. Try list_windows."]
            }
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            guard let img = try? await Capture.window(id: id, scale: scale, shadow: false) else { return permissionError() }
            return result(Shot(image: img, scale: scale), what: name)
        case "select_area":
            let shot: Shot? = await withCheckedContinuation { cont in
                Toast.show("An agent asks you to select an area (Esc to refuse)")
                SelectionController.start(mode: .area) { cont.resume(returning: $0) }
            }
            guard let shot else { return ["ok": false, "error": "The user cancelled the selection."] }
            return result(shot, what: "the selected area", announce: false)
        case "latest_capture":
            guard let item = History.shared.recent.first(where: { !$0.video }),
                  let src = CGImageSourceCreateWithURL(item.url as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                return ["ok": false, "error": "No screenshot in the history yet."]
            }
            return ["ok": true, "path": item.path, "png_base64": preview(img)?.base64EncodedString() ?? ""]
        case "list_windows":
            let list = await windowList().map { "\($0.app) — \($0.title)" }
            return ["ok": true, "text": list.joined(separator: "\n")]
        default:
            return ["ok": false, "error": "Unknown tool"]
        }
    }

    private static func permissionError() -> [String: Any] {
        ["ok": false, "error": "SuperShot could not capture the screen. Check its Screen Recording permission."]
    }

    private static func result(_ shot: Shot, what: String, announce: Bool = true) -> [String: Any] {
        let name = Output.fileName(for: shot)
        let folder = Prefs.shared.afterSave ? Output.folder : FileManager.default.temporaryDirectory
        guard let file = Output.save(shot, to: Output.uniqueURL(folder.appendingPathComponent(name))) else {
            return ["ok": false, "error": "Could not save the screenshot."]
        }
        // Every agent capture is visible to the user.
        if announce { Toast.show("An agent took a screenshot of \(what)") }
        if Prefs.shared.keepHistory { History.shared.add(file, video: false) }
        return ["ok": true, "path": file.path, "png_base64": preview(shot.image)?.base64EncodedString() ?? ""]
    }

    /// PNG scaled so the long side is at most 1568 px, the size vision models work best with.
    static func preview(_ image: CGImage, maxSide: CGFloat = 1568) -> Data? {
        let k = min(1, maxSide / CGFloat(max(image.width, image.height)))
        var img = image
        if k < 1 {
            let w = Int(CGFloat(image.width) * k), h = Int(CGFloat(image.height) * k)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let scaled = ctx.makeImage() else { return nil }
            img = scaled
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    private static func windowList() async -> [(id: CGWindowID, app: String, title: String, area: CGFloat)] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        return content.windows.compactMap { w in
            guard w.windowLayer == 0, w.frame.width > 80, w.frame.height > 60,
                  let app = w.owningApplication, app.processID != me else { return nil }
            return (w.windowID, app.applicationName, w.title ?? "", w.frame.width * w.frame.height)
        }
    }

    /// Largest visible window whose app name or bundle ID contains `app`.
    private static func findWindow(app: String) async -> (CGWindowID, String)? {
        guard !app.isEmpty, let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        else { return nil }
        let matches = content.windows.filter { w in
            guard w.windowLayer == 0, let a = w.owningApplication else { return false }
            return a.applicationName.lowercased().contains(app) || a.bundleIdentifier.lowercased().contains(app)
        }
        guard let best = matches.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return nil }
        return (best.windowID, best.owningApplication?.applicationName ?? app)
    }
}
