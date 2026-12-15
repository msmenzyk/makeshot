import AppKit
import SwiftUI

/// File name tokens for the app name, the window title and a counter.
/// %a app name, %t window title, %n counter (%n3 pads the counter to 3 digits).
enum NameTokens {
    static func expand(_ template: String, app: String?, title: String?, counter: Int) -> String {
        var out = ""
        let chars = Array(template)
        var i = 0
        while i < chars.count {
            guard chars[i] == "%", i + 1 < chars.count else { out.append(chars[i]); i += 1; continue }
            switch chars[i + 1] {
            case "a":
                out += clean(app) ?? "App"
                i += 2
            case "t":
                out += clean(title) ?? clean(app) ?? "Window"
                i += 2
            case "n":
                var j = i + 2, digits = ""
                while j < chars.count, chars[j].isASCII, chars[j].isNumber, digits.count < 2 { digits.append(chars[j]); j += 1 }
                let width = Int(digits) ?? 0
                let number = String(max(counter, 0))
                out += String(repeating: "0", count: max(width - number.count, 0)) + number
                i = j
            default:
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    /// Text that is safe inside a file name, or nil when nothing is left.
    static func clean(_ text: String?) -> String? {
        guard var t = text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let bad = CharacterSet(charactersIn: "/\\:\0%").union(.controlCharacters)
        t = t.components(separatedBy: bad).joined(separator: "-")
        if t.count > 60 { t = String(t.prefix(60)) }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: ". -").union(.whitespaces))
        return t.isEmpty ? nil : t
    }
}

/// The app and window that were in front when the capture started (MakeShot itself is in front later).
@MainActor
enum CaptureContext {
    static var app: String?
    static var title: String?

    static func refresh() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        app = front.localizedName
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        // The list is ordered front to back.
        title = info.first {
            ($0[kCGWindowOwnerPID as String] as? Int32) == front.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0
                && !(($0[kCGWindowName as String] as? String) ?? "").isEmpty
        }?[kCGWindowName as String] as? String
    }
}

/// Counter for the %n file name token. It grows each time a file is saved with the default name.
@MainActor
enum NameCounter {
    static var next: Int { Prefs.shared.d.object(forKey: "nameCounter") as? Int ?? Prefs.shared.nameCounterStart }
    static func advance() { Prefs.shared.set(next + 1, "nameCounter") }
}

extension Prefs {
    /// JPEG quality from 0.1 to 1, used when the format is JPEG.
    var jpegQuality: Double {
        get { min(max(d.object(forKey: "jpegQuality") as? Double ?? 0.9, 0.1), 1) }
        set { set(newValue, "jpegQuality") }
    }
    /// First number of the %n token. Changing it restarts the counter.
    var nameCounterStart: Int {
        get { d.object(forKey: "nameCounterStart") as? Int ?? 1 }
        set { set(newValue, "nameCounterStart"); set(newValue, "nameCounter") }
    }
    /// "auto", "vertical" or "horizontal".
    var scrollDirection: String {
        get { d.string(forKey: "scrollDirection") ?? "auto" }
        set { set(newValue, "scrollDirection") }
    }
    var autoScroll: Bool { get { d.bool(forKey: "autoScroll") } set { set(newValue, "autoScroll") } }
    var cropNotch: Bool {
        get { d.object(forKey: "cropNotch") as? Bool ?? true }
        set { set(newValue, "cropNotch") }
    }
}

/// Cuts the notch strip off a full screen shot of a fullscreen app.
enum NotchCrop {
    /// Pixel rectangle to keep, or nil when nothing should be cut.
    static func keepRect(width: Int, height: Int, scale: CGFloat, topInset: CGFloat) -> CGRect? {
        let cut = Int((topInset * scale).rounded())
        guard cut > 0, cut < height else { return nil }
        return CGRect(x: 0, y: cut, width: width, height: height - cut)
    }

    /// A fullscreen app fills the screen below the notch, so its window is as wide as the screen
    /// and reaches (almost) down from the notch inset to the bottom edge. Rectangles are in points, top-left origin.
    static func isFullscreen(window: CGRect, screen: CGRect, topInset: CGFloat) -> Bool {
        guard topInset > 0 else { return false }
        return abs(window.width - screen.width) <= 2 && window.height >= screen.height - topInset - 2
            && window.minY <= screen.minY + topInset + 2
    }

    /// Notch height for a screen: the safe area, or the height of the strip beside the notch.
    @MainActor static func inset(of screen: NSScreen) -> CGFloat {
        max(screen.safeAreaInsets.top, screen.auxiliaryTopLeftArea?.height ?? 0)
    }

    /// Is the frontmost app's window fullscreen on this screen? Uses the window list, no extra permission.
    @MainActor static func frontAppIsFullscreen(on screen: NSScreen) -> Bool {
        let inset = inset(of: screen)
        guard inset > 0, let front = NSWorkspace.shared.frontmostApplication else { return false }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let screenTL = CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.contains { w in
            guard (w[kCGWindowOwnerPID as String] as? Int32) == front.processIdentifier, (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let width = b["Width"], let height = b["Height"] else { return false }
            return isFullscreen(window: CGRect(x: x, y: y, width: width, height: height), screen: screenTL, topInset: inset)
        }
    }

    @MainActor static func apply(to image: CGImage, screen: NSScreen) -> CGImage {
        guard Prefs.shared.cropNotch, frontAppIsFullscreen(on: screen),
              let keep = keepRect(width: image.width, height: image.height, scale: screen.backingScaleFactor, topInset: inset(of: screen)),
              let cropped = image.cropping(to: keep) else { return image }
        return cropped
    }
}

/// Arrow keys nudge the cursor in the selection overlay: 1 point, 10 with Shift.
enum ArrowNudge {
    /// Move in view coordinates (y grows upwards), or nil for a key that is not an arrow.
    static func delta(keyCode: Int, shift: Bool) -> CGVector? {
        let step: CGFloat = shift ? 10 : 1
        switch keyCode {
        case 123: return CGVector(dx: -step, dy: 0)
        case 124: return CGVector(dx: step, dy: 0)
        case 125: return CGVector(dx: 0, dy: -step)
        case 126: return CGVector(dx: 0, dy: step)
        default: return nil
        }
    }

    static func moved(_ p: NSPoint, by v: CGVector, in bounds: NSRect) -> NSPoint {
        NSPoint(x: min(max(p.x + v.dx, bounds.minX), bounds.maxX), y: min(max(p.y + v.dy, bounds.minY), bounds.maxY))
    }
}

/// Settings for the capture extras. One section, shown in Settings → Screenshots.
struct CaptureExtrasSettings: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Section("Capture extras") {
            HStack {
                Text("JPEG quality")
                Slider(value: Binding(get: { p.jpegQuality }, set: { p.jpegQuality = $0 }), in: 0.1...1)
                Text("\(Int(p.jpegQuality * 100))%").font(.system(.body, design: .monospaced)).frame(width: 44, alignment: .trailing)
            }
            Text("File name tokens: %a app name, %t window title, %n counter (%n3 gives 001)")
                .font(.caption).foregroundStyle(.secondary)
            Stepper("Counter starts at \(p.nameCounterStart)", value: Binding(get: { p.nameCounterStart }, set: { p.nameCounterStart = $0 }), in: 0...999_999)
            Toggle("Cut the notch area from full screen shots of fullscreen apps", isOn: Binding(get: { p.cropNotch }, set: { p.cropNotch = $0 }))
            Picker("Scrolling capture direction", selection: Binding(get: { p.scrollDirection }, set: { p.scrollDirection = $0 })) {
                Text("Detect").tag("auto")
                Text("Vertical").tag("vertical")
                Text("Horizontal").tag("horizontal")
            }
            Toggle("Auto-scroll during scrolling capture (needs Accessibility)", isOn: Binding(get: { p.autoScroll }, set: { p.autoScroll = $0 }))
        }
    }
}
