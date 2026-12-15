import Foundation
import Testing
@testable import MakeShot

@MainActor @Suite struct NameSanitizeTests {
    @Test func keepsPlainName() {
        #expect(Output.sanitizedName("Login bug", ext: "png") == "Login bug.png")
    }

    @Test func doesNotDoubleTheExtension() {
        #expect(Output.sanitizedName("shot.PNG", ext: "png") == "shot.png")
    }

    @Test func replacesPathCharacters() {
        #expect(Output.sanitizedName("a/b:c\\d", ext: "png") == "a-b-c-d.png")
    }

    @Test func noTraversalOrHiddenFiles() {
        let n = Output.sanitizedName("../../etc", ext: "png")!
        #expect(!n.contains("/"))
        #expect(!n.hasPrefix("."))
    }

    @Test func emptyKeepsDefault() {
        #expect(Output.sanitizedName("   ", ext: "png") == nil)
        #expect(Output.sanitizedName("...", ext: "png") == nil)
    }

    @Test func limitsLength() {
        let n = Output.sanitizedName(String(repeating: "a", count: 400), ext: "jpg")!
        #expect(n.count == 154)
    }
}
