import AppKit
import SwiftUI

/// One shortcut, then pick the capture type from a bar at the bottom of the screen, like CleanShot X.
@MainActor
enum AllInOne {
    private static var panel: NSPanel?

    /// Actions shown in the bar, in order; the number keys 1 to 8 follow this order.
    static let actions: [HotKeyAction] = [.area, .window, .fullscreen, .ocr, .scrolling, .previousArea, .timer, .record]

    static func toggle(run: @escaping (HotKeyAction) -> Void) {
        if panel != nil { close(); return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let remember = Prefs.shared.allInOneRemember
        let last = remember ? HotKeyAction(rawValue: Prefs.shared.allInOneLast).flatMap { actions.contains($0) ? $0 : nil } : nil
        let view = AllInOneBar(actions: actions, last: last) { action in
            if remember { Prefs.shared.allInOneLast = action.rawValue }
            close()
            // Let the bar disappear before a capture freezes the screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { run(action) }
        }
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let p = KeyPanel(contentRect: NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 80,
                                             width: size.width, height: size.height),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = host
        p.onKey = { event in
            if event.keyCode == 53 { close(); return true } // Esc
            // Return repeats the last choice when the bar remembers it.
            if event.keyCode == 36 || event.keyCode == 76, let last {
                Prefs.shared.allInOneLast = last.rawValue
                close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { run(last) }
                return true
            }
            if let n = Int(event.charactersIgnoringModifiers ?? ""), (1...actions.count).contains(n) {
                let a = actions[n - 1]
                close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { run(a) }
                return true
            }
            return false
        }
        Focus.take()
        p.makeKeyAndOrderFront(nil)
        panel = p
    }

    static func close() {
        panel?.orderOut(nil)
        panel = nil
        Focus.restore()
    }
}

/// Borderless panel that can take key presses (Esc and number keys).
final class KeyPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    /// The All-In-One bar closes like a menu when you click elsewhere; other panels set this to false.
    var closesOnResign = true
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
    override func resignKey() {
        super.resignKey()
        // Clicking elsewhere closes the bar, like a menu.
        MainActor.assumeIsolated { if self.closesOnResign && self.isVisible { AllInOne.close() } }
    }
}

struct AllInOneBar: View {
    let actions: [HotKeyAction]
    var last: HotKeyAction?
    let pick: (HotKeyAction) -> Void

    private func short(_ a: HotKeyAction) -> String {
        switch a {
        case .area: "Area"
        case .window: "Window"
        case .fullscreen: "Screen"
        case .ocr: "Text"
        case .previousArea: "Previous"
        case .timer: "Timer"
        case .record: "Record"
        case .allInOne: "All"
        case .agent: "Agent"
        case .scrolling: "Scroll"
        default: a.title
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(actions.enumerated()), id: \.offset) { i, a in
                if a == .record { Divider().frame(height: 44).overlay(Color.white.opacity(0.15)) }
                BarButton(number: i + 1, title: short(a), symbol: a.symbol, accent: a == .record, remembered: a == last) { pick(a) }
            }
        }
        .padding(8)
        .background(Brand.ink.opacity(0.92))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.12)))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

private struct BarButton: View {
    let number: Int
    let title: String
    let symbol: String
    var accent = false
    var remembered = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                    .foregroundStyle(accent ? Color.red : (hover ? Brand.pool : .white))
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                Text("\(number)").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(Brand.zinc)
            }
            .frame(width: 70, height: 72)
            .background(hover ? Color.white.opacity(0.08) : .clear)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(remembered ? Brand.pool : .clear, lineWidth: 1.5))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
