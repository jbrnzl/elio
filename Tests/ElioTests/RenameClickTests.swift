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

@MainActor
struct InlineRenameTests {
    @Test func aClickOnTheSelectedNameOrADoubleClickEdits() {
        #expect(ItemRow.clickRenames(active: true, clickCount: 1))
        #expect(ItemRow.clickRenames(active: false, clickCount: 2))
        #expect(!ItemRow.clickRenames(active: false, clickCount: 1))
    }

    @Test func aRenamedFilKeepsItsName() {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let fil = Fil(title: "example.com", currentURL: URL(string: "https://example.com"))
        store.fils = [fil]
        store.rename(fil.id, to: "Recettes")
        #expect(store.fils[0].title == "Recettes")
        #expect(store.fils[0].renamed)
    }
}
