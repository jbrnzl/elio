import Foundation
import Testing
@testable import Elio

@MainActor
struct SidebarMenuTests {
    @Test func theMenuFitsInTheNarrowestSidebar() {
        #expect(SidebarMenu.width(in: Store.defaultSidebarWidth) == 222)
        #expect(SidebarMenu.width(in: Store.sidebarWidths.lowerBound) < Store.sidebarWidths.lowerBound)
    }

    @Test func theShieldStaysWhileASitesAdsAreLetThrough() {
        #expect(!AddressButtons.showsBlocker(site: "example.com", enabled: true, allowed: false, hover: false))
        #expect(AddressButtons.showsBlocker(site: "example.com", enabled: true, allowed: false, hover: true))
        #expect(AddressButtons.showsBlocker(site: "example.com", enabled: true, allowed: true, hover: false))
        #expect(!AddressButtons.showsBlocker(site: "example.com", enabled: false, allowed: true, hover: true))
        #expect(!AddressButtons.showsBlocker(site: nil, enabled: true, allowed: false, hover: true))
    }

    @Test func theDownloadsFollowThePinnedSidebar() {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let saved = (store.barPlace, store.sidebarPinned)
        defer { (store.barPlace, store.sidebarPinned) = saved }
        store.barPlace = .page
        store.sidebarPinned = true
        #expect(!store.downloadsInBar)
        store.sidebarPinned = false
        #expect(store.downloadsInBar)
        store.downloadsOpen = true
        #expect(!store.sidebarVisible)
        store.barPlace = .sidebar
        #expect(!store.downloadsInBar)
        #expect(store.sidebarVisible)
    }
}
