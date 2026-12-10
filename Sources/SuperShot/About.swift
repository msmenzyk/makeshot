import AppKit

/// About panel, plus the support links used by the menu.
@MainActor
enum About {
    static let website = URL(string: "https://mtl.dev")!
    static let repo = URL(string: "https://github.com/msmenzyk/supershot")!
    static let email = "mariusz@mtl.dev"

    static var version: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let b = info?["CFBundleVersion"] as? String ?? "0"
        return "\(v) (\(b))"
    }

    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSMutableAttributedString()
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        center.paragraphSpacing = 4
        func line(_ text: String, link: URL? = nil, secondary: Bool = false) {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11),
                .paragraphStyle: center,
                .foregroundColor: secondary ? NSColor.secondaryLabelColor : NSColor.labelColor,
            ]
            if let link { attrs[.link] = link }
            credits.append(NSAttributedString(string: text + "\n", attributes: attrs))
        }
        line("Screenshots, annotations and OCR for macOS.", secondary: true)
        line("")
        line("Made by Mariusz Smenżyk · mtl.dev")
        line("mtl.dev", link: website)
        line(email, link: URL(string: "mailto:\(email)"))
        line("Source code and issues on GitHub", link: repo)
        line("MIT License", secondary: true)

        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "SuperShot",
            .applicationVersion: version,
            .version: "",
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "© 2026 Mariusz Smenżyk · mtl.dev",
        ])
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

    private static var systemLine: String {
        "SuperShot \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }
}
