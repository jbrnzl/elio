import AppKit
import Testing
@testable import Elio

@MainActor
struct RenameClickTests {
    @Test func clickOnTheFieldKeepsEditing() {
        let field = NSTextField(string: "Safari")
        #expect(isInTextField(field))
    }

    @Test func clickInsideTheFieldEditorKeepsEditing() {
        let field = NSTextField(string: "Safari")
        let inner = NSView()
        field.addSubview(inner)
        #expect(isInTextField(inner))
        #expect(isInTextField(NSTextView()))
    }

    @Test func clickElsewhereEndsEditing() {
        let container = NSView()
        let row = NSView()
        container.addSubview(row)
        #expect(!isInTextField(row))
        #expect(!isInTextField(nil))
    }
}
