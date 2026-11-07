import Foundation
import Testing
@testable import Elio

@MainActor
struct ArcImportTests {
    private func arc() throws -> ArcImport {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/arc-sidebar.json")
        return try ArcImport.parse(Data(contentsOf: url))
    }

    private func store() -> Store {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)")
        return Store(folder: folder, live: false)
    }

    @Test func iconsComeThroughUnchanged() throws {
        let icons = try arc().spaces.map(\.emoji)
        #expect(icons == ["\u{1F604}", "\u{1F525}", "\u{1F5DE}\u{FE0F}", nil, "\u{1F4AC}"])
    }

    @Test func singleColorAndGradientThemes() throws {
        let themes = try arc().spaces.map(\.theme)
        #expect(themes.map { $0?.colors.count } == [1, 2, 3, 1, 1])
        // Extended sRGB is clamped into range.
        #expect(themes[0]?.colors[0] == SpaceColor(red: 0, green: 0.5009734034538269, blue: 0.4249119758605957))
        // The transparent overlay color is left out, the visible one kept.
        #expect(themes[2]?.colors.last?.green ?? 0 > 0.8)
    }

    @Test func grainAndIntensity() throws {
        let themes = try arc().spaces.map(\.theme)
        #expect(themes.map { $0?.grain } == [0, 0.85, 0.65, 0, 0])
        #expect(themes[1]?.intensity == 0.681640625)
        #expect(themes[0]?.intensity == 1)
    }

    @Test func plainBackgroundForEachAppearance() throws {
        let themes = try arc().spaces.map(\.theme)
        #expect(themes.allSatisfy { $0?.light != nil && $0?.dark != nil })
        // Arc's dark backgrounds are deep, its light ones near white.
        #expect(themes.allSatisfy { ($0?.dark?.green ?? 1) < 0.2 && ($0?.light?.green ?? 0) > 0.85 })
    }

    @Test func accentIsTheFirstBackgroundColor() throws {
        for space in try arc().spaces {
            #expect(space.color == space.theme?.colors.first)
        }
    }

    @Test func arcWinsOnReimport() throws {
        let store = store()
        store.spaces = [Space(name: "Space B", emoji: "☕️", color: SpaceColor.presets[0].1)]
        store.importSidebar(try arc())
        let b = try #require(store.spaces.first { $0.name == "Space B" })
        #expect(b.emoji == "\u{1F525}")
        #expect(b.theme?.colors.count == 2)
        #expect(b.color == b.theme?.colors.first)
        #expect(store.spaces.count == 5)
    }

    @Test func namesGivenInArcStayAfterImport() throws {
        let store = store()
        store.importSidebar(try arc())
        let named = try #require(store.fils.first { $0.homeURL == URL(string: "https://example.com/1") })
        #expect(named.title == "QA")
        #expect(named.renamed)
        let untitled = try #require(store.fils.first { $0.homeURL == URL(string: "https://example.com/0") })
        #expect(untitled.title == "Example 0")
        #expect(!untitled.renamed)
        let sameAsPage = try #require(store.fils.first { $0.homeURL == URL(string: "https://example.com/2") })
        #expect(!sameAsPage.renamed)
    }

    @Test func spacesSavedBeforeThemesStillDecode() throws {
        let old = #"{"id":"6F9F1D2E-6C1B-4B8C-9C55-1A2B3C4D5E6F","name":"Perso","emoji":"🪐","layout":[]}"#
        let space = try JSONDecoder().decode(Space.self, from: Data(old.utf8))
        #expect(space.theme == nil)
        #expect(space.emoji == "🪐")
    }
}
