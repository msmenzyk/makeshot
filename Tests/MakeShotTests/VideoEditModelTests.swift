import AVFoundation
import Foundation
import Testing
@testable import MakeShot

@Test func newModelKeepsTheWholeVideo() {
    let m = VideoEditModel(sourceDuration: 10)
    #expect(m.clips == [VideoClip(start: 0, end: 10)])
    #expect(m.duration == 10)
    #expect(!m.isEdited)
}

@Test func splitMakesTwoClipsAndKeepsTheLength() {
    var m = VideoEditModel(sourceDuration: 10)
    var ok = m.split(atEditTime: 4)
    #expect(ok)
    #expect(m.clips == [VideoClip(start: 0, end: 4), VideoClip(start: 4, end: 10)])
    #expect(m.duration == 10)
    #expect(m.isEdited)
}

@Test func splitRefusesTinyPiecesAndOutOfRange() {
    var m = VideoEditModel(sourceDuration: 10)
    var ok = m.split(atEditTime: 0)
    #expect(!ok)
    ok = m.split(atEditTime: 0.01)
    #expect(!ok)
    ok = m.split(atEditTime: 10)
    #expect(!ok)
    ok = m.split(atEditTime: 11)
    #expect(!ok)
    #expect(m.clips.count == 1)
    m.split(atEditTime: 5)
    ok = m.split(atEditTime: 5)
    #expect(!ok)
}

@Test func deletingAMiddleClipClosesTheGap() {
    var m = VideoEditModel(sourceDuration: 10)
    m.split(atEditTime: 3)
    m.split(atEditTime: 6)
    m.selected = 1
    var ok = m.deleteSelected()
    #expect(ok)
    #expect(m.clips == [VideoClip(start: 0, end: 3), VideoClip(start: 6, end: 10)])
    #expect(m.duration == 7)
    #expect(m.selected == nil)
    // Edit time 3 now plays source time 6.
    #expect(m.sourceTime(atEditTime: 3) == 6)
    #expect(m.sourceTime(atEditTime: 5) == 8)
}

@Test func lastClipAndMissingSelectionCannotBeDeleted() {
    var m = VideoEditModel(sourceDuration: 5)
    var ok = m.deleteSelected()
    #expect(!ok)
    m.selected = 0
    ok = m.deleteSelected()
    #expect(!ok)
    #expect(m.clips.count == 1)
}

@Test func splitAfterADeleteUsesEditTime() {
    var m = VideoEditModel(sourceDuration: 10)
    m.split(atEditTime: 2)
    m.deleteClip(0)               // keeps source 2...10
    var ok = m.split(atEditTime: 3)
    #expect(ok) // source 5
    #expect(m.clips == [VideoClip(start: 2, end: 5), VideoClip(start: 5, end: 10)])
}

@Test func clipLookupAndEdges() {
    var m = VideoEditModel(sourceDuration: 9)
    m.split(atEditTime: 3)
    m.split(atEditTime: 6)
    #expect(m.clipIndex(atEditTime: 0) == 0)
    #expect(m.clipIndex(atEditTime: 3) == 1)
    #expect(m.clipIndex(atEditTime: 9) == 2)
    #expect(m.clipIndex(atEditTime: 9.5) == nil)
    #expect(m.edges == [0, 3, 6, 9])
    #expect(m.edge(after: 3) == 6)
    #expect(m.edge(after: 9) == nil)
    #expect(m.edge(before: 3) == 0)
    #expect(m.edge(before: 0) == nil)
    #expect(m.editStart(ofClip: 2) == 6)
}

@Test func steppingStaysInsideTheVideo() {
    let m = VideoEditModel(sourceDuration: 1)
    #expect(abs(m.step(0.5, frames: 10, frameDuration: 0.01) - 0.6) < 1e-9)
    #expect(m.step(0.02, frames: -10, frameDuration: 0.01) == 0)
    #expect(m.step(0.95, frames: 10, frameDuration: 0.01) == 1)
}

@Test func keyMapFollowsTheShortcutList() {
    func key(_ c: String, cmd: Bool = false, shift: Bool = false, opt: Bool = false) -> VideoEditorAction? {
        VideoEditorAction.from(keyCode: 0, chars: c, command: cmd, shift: shift, option: opt)
    }
    func key(_ code: UInt16, _ c: String, cmd: Bool = false, shift: Bool = false, opt: Bool = false) -> VideoEditorAction? {
        VideoEditorAction.from(keyCode: code, chars: c, command: cmd, shift: shift, option: opt)
    }
    #expect(key("v") == .selectTool)
    #expect(key("b") == .cutTool)
    #expect(key("b", cmd: true) == .split)
    #expect(key("=", cmd: true) == .zoomIn)
    #expect(key("-", cmd: true) == .zoomOut)
    #expect(key("z", shift: true) == .fit)
    #expect(key("e", cmd: true) == .exportVideo)
    #expect(key("e", cmd: true, shift: true) == .exportFrame)
    #expect(key(51, "") == .deleteSegment)
    #expect(key(123, "") == .step(frames: -1))
    #expect(key(124, "", shift: true) == .step(frames: 10))
    #expect(key(123, "", shift: true) == .step(frames: -10))
    #expect(key(124, "", opt: true) == .clipEdge(forward: true))
    #expect(key(123, "", cmd: true) == .startEnd(forward: false))
    #expect(key("q") == nil)
}

@MainActor @Test func editVideoLinkIsParsed() {
    #expect(URLCommands.parse(URL(string: "makeshot://edit-video?path=/tmp/a%20b.mp4")!) == .editVideo(URL(fileURLWithPath: "/tmp/a b.mp4")))
    #expect(URLCommands.parse(URL(string: "makeshot://edit-video?path=a.mp4")!) == nil)
    #expect(URLCommands.parse(URL(string: "makeshot://edit-video")!) == nil)
}
