import AppKit
import SwiftUI
import Testing
@testable import MakeShot

@MainActor
struct SettingsSnapshotTests {
    @Test func sidebarListsEveryPane() {
        let tabs = SettingsView.items.map(\.tab)
        #expect(Set(tabs) == Set(SettingsTab.allCases))
        #expect(tabs.count == SettingsTab.allCases.count)
    }

    /// Renders each pane to a PNG, only when MAKESHOT_SNAPSHOT_DIR is set (for design review).
    @Test func renderPanesWhenAsked() throws {
        guard let dir = ProcessInfo.processInfo.environment["MAKESHOT_SNAPSHOT_DIR"] else { return }
        _ = NSApplication.shared
        for tab in SettingsTab.allCases {
            SettingsNav.shared.tab = tab
            let root = SettingsView()
                .environmentObject(Prefs.shared)
                .environmentObject(SettingsNav.shared)
                .environmentObject(SlackAccounts.shared)
            let host = NSHostingView(rootView: root)
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 640)
            let w = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: "\(dir)/settings-\(tab.rawValue).png"))
        }
    }
}
