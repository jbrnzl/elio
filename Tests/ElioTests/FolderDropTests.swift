import Foundation
import Testing
@testable import Elio

@MainActor
struct FolderDropTests {
    private let fil = SidebarDrag.Item.fil(UUID())
    private let folder = SidebarDrag.Item.folder(UUID())

    @Test func filOverFolderWaitsForDrop() {
        #expect(SidebarDrag.waitsForDrop(fil, onto: folder))
    }

    @Test func otherTargetsMoveRightAway() {
        #expect(!SidebarDrag.waitsForDrop(fil, onto: .fil(UUID())))
        #expect(!SidebarDrag.waitsForDrop(fil, onto: .pins))
        #expect(!SidebarDrag.waitsForDrop(folder, onto: .folder(UUID())))
    }
}
