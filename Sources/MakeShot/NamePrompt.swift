import AppKit

/// Small floating panel that asks for a file name before a capture is saved.
/// Enter confirms the typed name, Esc keeps the default one.
@MainActor
enum NamePrompt {
    private static var panel: NSPanel?
    private static var delegate: FieldDelegate?

    /// `completion` gets the new file name (with extension), or nil to keep the default.
    static func ask(defaultName: String, completion: @escaping (String?) -> Void) {
        panel?.orderOut(nil)
        let ext = (defaultName as NSString).pathExtension
        let stem = (defaultName as NSString).deletingPathExtension

        let field = NSTextField(string: stem)
        field.frame = NSRect(x: 16, y: 16, width: 348, height: 24)
        let hint = NSTextField(labelWithString: "Name the screenshot. Enter saves, Esc keeps the default.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 16, y: 46, width: 348, height: 16)

        let size = NSSize(width: 380, height: 76)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2,
                           width: size.width, height: size.height)
        let p = NSPanel(contentRect: frame, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel, .utilityWindow],
                        backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.contentView?.addSubview(hint)
        p.contentView?.addSubview(field)

        var done = false
        let finish: (String?) -> Void = { name in
            guard !done else { return }
            done = true
            p.orderOut(nil)
            panel = nil
            delegate = nil
            completion(name)
        }
        let d = FieldDelegate(
            onEnter: { finish(Output.sanitizedName(field.stringValue, ext: ext)) },
            onEscape: { finish(nil) })
        field.delegate = d
        delegate = d
        panel = p

        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    private final class FieldDelegate: NSObject, NSTextFieldDelegate {
        let onEnter: () -> Void
        let onEscape: () -> Void
        init(onEnter: @escaping () -> Void, onEscape: @escaping () -> Void) {
            self.onEnter = onEnter
            self.onEscape = onEscape
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) { onEnter(); return true }
            if selector == #selector(NSResponder.cancelOperation(_:)) { onEscape(); return true }
            return false
        }
    }
}
