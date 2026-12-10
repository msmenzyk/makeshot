import AppKit
import SwiftUI

/// mtl.dev brand colours, shared by the About window.
enum Brand {
    static let ink = Color(red: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255)
    static let pool = Color(red: 0x5B / 255, green: 0xB7 / 255, blue: 0xE2 / 255) // pool-400
    static let zinc = Color(red: 0xA1 / 255, green: 0xA1 / 255, blue: 0xAA / 255)
    static let line = Color.white.opacity(0.14)

    /// Condensed bold, close to the Oswald headings on mtl.dev.
    static func display(_ size: CGFloat) -> Font {
        Font(NSFont.systemFont(ofSize: size, weight: .bold, width: .condensed))
    }
}

/// About window in the mtl.dev style, plus the support links used by the menu.
@MainActor
enum About {
    static let website = URL(string: "https://mtl.dev")!
    static let repo = URL(string: "https://github.com/msmenzyk/supershot")!
    static let sponsor = URL(string: "https://github.com/sponsors/msmenzyk")!
    static let email = "mariusz@mtl.dev"
    private static var window: NSWindow?

    static var version: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let b = info?["CFBundleVersion"] as? String ?? "0"
        return "\(v) (\(b))"
    }

    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        if let window { window.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentViewController: NSHostingController(rootView: AboutView()))
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.backgroundColor = NSColor(srgbRed: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255, alpha: 1)
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    /// New GitHub issue with the app and macOS versions filled in.
    static func reportProblem() {
        var c = URLComponents(url: repo.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "body", value: "What happened:\n\nWhat I expected:\n\n---\n\(systemLine)")]
        NSWorkspace.shared.open(c.url!)
    }

    static func contact() {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = email
        c.queryItems = [URLQueryItem(name: "subject", value: "SuperShot"),
                        URLQueryItem(name: "body", value: "\n\n---\n\(systemLine)")]
        if let url = c.url { NSWorkspace.shared.open(url) }
    }

    static func donate() { NSWorkspace.shared.open(sponsor) }

    private static var systemLine: String {
        "SuperShot \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }
}

private struct AboutView: View {
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .padding(.top, 44)

            Text("SUPERSHOT")
                .font(Brand.display(40))
                .tracking(2)
                .foregroundStyle(.white)
                .padding(.top, 14)
            Text("Version \(About.version)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Brand.zinc)
                .padding(.top, 2)
            Text("Screenshots, annotations and OCR\nfor macOS.")
                .font(.system(size: 14))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.85))
                .padding(.top, 14)

            Rectangle().fill(Brand.pool).frame(width: 40, height: 3).padding(.vertical, 22)

            Text("MADE BY")
                .font(Brand.display(13))
                .tracking(1.5)
                .foregroundStyle(Brand.zinc)
            Text("Mariusz Smenżyk · mtl.dev")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .padding(.top, 4)

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    LinkButton(title: "mtl.dev", symbol: "globe") { NSWorkspace.shared.open(About.website) }
                    LinkButton(title: "Email", symbol: "envelope") { About.contact() }
                }
                HStack(spacing: 8) {
                    LinkButton(title: "GitHub", symbol: "chevron.left.forwardslash.chevron.right") { NSWorkspace.shared.open(About.repo) }
                    LinkButton(title: "Report a problem", symbol: "exclamationmark.bubble") { About.reportProblem() }
                }
                LinkButton(title: "Sponsor SuperShot", symbol: "heart.fill", primary: true) { About.donate() }
            }
            .padding(.horizontal, 36)
            .padding(.top, 24)

            Spacer(minLength: 16)
            Text("MIT License · © 2026 Mariusz Smenżyk · mtl.dev")
                .font(.system(size: 11))
                .foregroundStyle(Brand.zinc)
                .padding(.bottom, 20)
        }
        .frame(width: 460, height: 590)
        .background(Brand.ink)
    }
}

/// Square button like the ones on mtl.dev (the site uses no rounded corners).
private struct LinkButton: View {
    let title: String
    let symbol: String
    var primary = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .foregroundStyle(primary ? Brand.ink : .white)
            .background(primary ? (hover ? Brand.pool.opacity(0.85) : Brand.pool) : (hover ? Color.white.opacity(0.08) : .clear))
            .overlay(Rectangle().stroke(primary ? Brand.pool : Brand.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
