import AppKit

/// SuperShot takes keyboard focus for its overlays. Afterwards focus goes back to the app the user was in,
/// otherwise keys and shortcuts such as ⌃⌘Space land in SuperShot, which has no window to receive them.
@MainActor
enum Focus {
    private static var previous: NSRunningApplication?

    /// Call before taking focus. Keeps the first app seen, so nested overlays restore to the right one.
    static func remember() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        previous = front
    }

    /// Gives focus back unless SuperShot now shows a window of its own (editor, Settings, Slack, issue).
    static func restore(after delay: TimeInterval = 0.25) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard NSApp.isActive, !hasOwnWindow, let app = previous, !app.isTerminated else { return }
            previous = nil
            app.activate()
        }
    }

    /// Remember the current app, then bring SuperShot forward.
    static func take() {
        remember()
        // The forced form on purpose: the cooperative activate() can be ignored when a hotkey, not a click, starts us.
        NSApp.activate(ignoringOtherApps: true)
    }

    /// When the last SuperShot window closes, give focus back.
    static func watchWindows() {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let w = note.object as? NSWindow, w.styleMask.contains(.titled) else { return }
                restore(after: 0.3)
            }
        }
    }

    /// A visible titled SuperShot window (not cards, toasts, masks or bars, which are borderless).
    static var hasOwnWindow: Bool {
        NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
    }
}
