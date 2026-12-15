import AppKit
import Carbon.HIToolbox
import Testing
@testable import MakeShot

@MainActor @Test func extraActionsHaveNoDefaultKey() {
    let extras = HotKeyAction.allCases.filter(\.isExtra)
    #expect(extras.count == 10)
    #expect(extras.allSatisfy { $0.defaultCombo == nil })
    // The original actions keep their keys, except the timer.
    let core = HotKeyAction.allCases.filter { !$0.isExtra && $0 != .timer }
    #expect(core.allSatisfy { $0.defaultCombo != nil })
}

@MainActor @Test func actionTitlesAndRawValuesAreUnique() {
    let all = HotKeyAction.allCases
    #expect(Set(all.map(\.rawValue)).count == all.count)
    #expect(Set(all.map(\.title)).count == all.count)
}

@MainActor @Test func extraActionUrlLinks() {
    let map: [(String, HotKeyAction)] = [
        ("restore-last", .restoreLast), ("history", .openHistory), ("toggle-pins", .togglePins),
        ("close-pins", .closePins), ("pin-last", .pinLast), ("pin-image", .pinImage),
        ("capture-area-copy", .copyArea), ("capture-area-save", .saveArea),
        ("capture-area-annotate", .annotateArea), ("capture-area-pin", .pinArea),
    ]
    for (name, action) in map {
        #expect(URLCommands.parse(URL(string: "makeshot://\(name)")!) == .action(action))
    }
}

@MainActor @Test func pinsToggleAndCloseAll() {
    PinWindow.closeAll()
    #expect(!PinWindow.hasPins)
    let shot = Shot(image: makeImage(40, 30, .red), scale: 1)
    PinWindow.pin(shot)
    PinWindow.pin(shot)
    #expect(PinWindow.hasPins)
    #expect(PinWindow.toggleVisibility() == false)
    #expect(PinWindow.hasPins)
    #expect(PinWindow.toggleVisibility() == true)
    PinWindow.closeAll()
    #expect(!PinWindow.hasPins)
}
