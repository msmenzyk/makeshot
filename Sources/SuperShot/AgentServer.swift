import AppKit
import Darwin
import Security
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
            // Only SuperShot's own --mcp binary, run by this user, may talk to the socket.
            guard let peer = AgentServer.authenticatedPeer(client) else {
                close(client)
                return
            }
            self?.serve(client, parent: peer.parent)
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
    nonisolated private func serve(_ client: Int32, parent: Client) {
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
            let response = AgentServer.consent(for: parent)
                ? await AgentServer.handle(request)
                : ["ok": false, "error": "The user did not allow this agent to use SuperShot."]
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

    // MARK: Peer checks

    /// The connecting process must run as this user and carry SuperShot's own code signature.
    /// Returns the process that started it (the agent, such as Claude Code), for the consent prompt.
    /// The agent that started the MCP process: pid plus start time, so a reused pid is a different agent.
    struct Client: Hashable, Sendable {
        let pid: pid_t
        let started: UInt64
        let path: String
    }

    nonisolated static func authenticatedPeer(_ fd: Int32) -> (pid: pid_t, parent: Client)? {
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return nil }
        var pid: pid_t = 0
        var len = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &len) == 0, pid > 0 else { return nil }
        guard signedLikeUs(pid) else { return nil }
        let ppid = processInfo(pid)?.ppid ?? 0
        let started = processInfo(ppid)?.started ?? 0
        return (pid, Client(pid: ppid, started: started, path: executablePath(ppid) ?? "an unknown program"))
    }

    nonisolated private static func executablePath(_ pid: pid_t) -> String? {
        guard pid > 1 else { return nil }
        var buf = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        return String(cString: buf)
    }

    /// True when `pid` satisfies SuperShot's own designated requirement (same signer and identifier).
    nonisolated private static func signedLikeUs(_ pid: pid_t) -> Bool {
        var me: SecCode?
        var staticMe: SecStaticCode?
        var requirement: SecRequirement?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &staticMe) == errSecSuccess, let staticMe,
              SecCodeCopyDesignatedRequirement(staticMe, [], &requirement) == errSecSuccess, let requirement else { return false }
        var peer: SecCode?
        let attrs = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &peer) == errSecSuccess, let peer else { return false }
        return SecCodeCheckValidity(peer, [], requirement) == errSecSuccess
    }

    nonisolated private static func processInfo(_ pid: pid_t) -> (ppid: pid_t, name: String, started: UInt64)? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let name = withUnsafeBytes(of: info.pbi_comm) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return (pid_t(info.pbi_ppid), name, info.pbi_start_tvsec &* 1_000_000 &+ info.pbi_start_tvusec)
    }

    /// Agents allowed until SuperShot quits, by the pid of the program that started the MCP process.
    private static var allowedClients: Set<Client> = []
    private static var deniedClients: Set<Client> = []

    /// Asks once per agent. "Don't Allow" is the default and "Allow" has no key equivalent.
    static func consent(for parent: Client) -> Bool {
        // No parent we can name (launchd or an orphan): never remembered, always refused.
        guard parent.pid > 1, parent.started > 0 else { return false }
        if allowedClients.contains(parent) { return true }
        if deniedClients.contains(parent) { return false }
        let name = (parent.path as NSString).lastPathComponent
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Let “\(name)” take screenshots?"
        alert.informativeText = "An AI agent started by\n\(parent.path)\n(process \(parent.pid)) wants to use SuperShot to see your screen. If you allow it, this process can take screenshots and read your latest capture until it or SuperShot quits. Each use shows a message."
        let deny = alert.addButton(withTitle: "Don't Allow")
        deny.keyEquivalent = "\r"
        let allow = alert.addButton(withTitle: "Allow")
        allow.keyEquivalent = ""
        let ok = alert.runModal() == .alertSecondButtonReturn
        if ok { allowedClients.insert(parent) } else { deniedClients.insert(parent) }
        return ok
    }

    /// Windows of these apps are never captured for agents.
    static let blockedApps = ["1password", "bitwarden", "lastpass", "dashlane", "keepass", "keychain access", "passwords"]

    static func isBlocked(app name: String, bundle: String) -> Bool {
        let n = name.lowercased(), b = bundle.lowercased()
        return blockedApps.contains { n.contains($0) || b.contains($0.replacingOccurrences(of: " ", with: "")) }
            || b == "com.apple.keychainaccess" || b == "com.apple.passwords"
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
            Toast.show("An agent read your latest screenshot")
            return ["ok": true, "path": item.path, "png_base64": preview(img)?.base64EncodedString() ?? ""]
        case "list_windows":
            Toast.show("An agent listed your open windows")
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
                  let app = w.owningApplication, app.processID != me,
                  !isBlocked(app: app.applicationName, bundle: app.bundleIdentifier) else { return nil }
            return (w.windowID, app.applicationName, w.title ?? "", w.frame.width * w.frame.height)
        }
    }

    /// Largest visible window whose app name or bundle ID contains `app`.
    private static func findWindow(app: String) async -> (CGWindowID, String)? {
        guard !app.isEmpty, let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        else { return nil }
        let matches = content.windows.filter { w in
            guard w.windowLayer == 0, let a = w.owningApplication,
                  !isBlocked(app: a.applicationName, bundle: a.bundleIdentifier) else { return false }
            return a.applicationName.lowercased().contains(app) || a.bundleIdentifier.lowercased().contains(app)
        }
        guard let best = matches.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return nil }
        return (best.windowID, best.owningApplication?.applicationName ?? app)
    }
}
