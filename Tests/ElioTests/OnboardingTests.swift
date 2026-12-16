import Foundation
import Testing
@testable import Elio

// Each step of the guided tour, done the way its card says: the action shown must lead to the next step.
@MainActor
@Suite(.serialized)
struct OnboardingTests {
    private let store = Store(library: Library(private: ()), live: false)

    private func scene() -> OnboardingScene {
        OnboardingScene(layer: store.coucheVisible ? store.coucheMode : nil, sidebarPinned: store.sidebarPinned, query: store.coucheQuery)
    }

    // A completed step waits for its check mark to show before the next one comes.
    private func advance(to step: OnboardingStep) async {
        for _ in 0..<80 where store.onboardingStep != step { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(store.onboardingStep == step)
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<80 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func everyStepWorksAsItsCardSays() async throws {
        store.fils = []
        store.activeID = nil
        store.beginOnboardingTasks()
        #expect(store.onboardingStep == .newTab)

        // ⌘T, an address, Enter.
        #expect(OnboardingStep.newTab.keys(scene()) == ["⌘", "T"])
        store.toggleCouche(.newFil)
        #expect(OnboardingStep.newTab.title(scene()) == "Tape une adresse ou une recherche, puis Entrée")
        store.coucheQuery = "lemonde.fr"
        #expect(store.coucheRows.first?.id == "direct")
        store.runSelected()
        #expect(store.fils.count == 1)
        await advance(to: .changePage)

        // ⌘L shows the page's address, ready to be replaced: what is typed opens in this tab.
        let tab = try #require(store.activeID)
        store.editURL()
        #expect(store.coucheVisible && store.coucheMode == .normal)
        #expect(OnboardingStep.changePage.title(scene()) == "Tape une adresse ou une recherche, puis Entrée")
        store.coucheQuery = "wikipedia.org"
        #expect(store.coucheRows.first?.id == "direct")
        store.runSelected()
        #expect(store.activeID == tab && store.fils.count == 1)
        await advance(to: .sidebar)

        // The sidebar found, at the edge or with ⌘S, whether it was kept open or not.
        let pinned = store.sidebarPinned
        store.sidebarPinned.toggle()
        await advance(to: .history)
        store.sidebarPinned = pinned

        // ⌘Y.
        #expect(OnboardingStep.history.keys(scene()) == ["⌘", "Y"])
        store.toggleFrise()
        #expect(store.showFrise)
        await advance(to: .closeHistory)

        // Escape.
        store.escapeHistory()
        #expect(!store.showFrise)
        if OnboardingStep.aiReady {
            await advance(to: .ask)
            // ⌘L, then ⌫ erases the selected address: « Résumer cette page » is offered on a loaded page; pages never load in tests.
            store.activeSession?.url = URL(string: "https://fr.wikipedia.org/wiki/Elio")
            #expect(OnboardingStep.ask.keys(scene()) == ["⌘", "L"])
            store.editURL()
            #expect(OnboardingStep.ask.title(scene()) == "Efface l’adresse")
            #expect(OnboardingStep.ask.keys(scene()) == ["⌫"])
            #expect(!store.coucheRows.contains { $0.id == "summary" })
            store.coucheQuery = ""
            #expect(OnboardingStep.ask.title(scene()) == "Choisis « Résumer cette page »")
            #expect(store.coucheRows.contains { $0.id == "summary" && $0.title == "Résumer cette page" })
            store.closeCouche()
        } else {
            await advance(to: .done)
        }
    }

    @Test func aFirstPageOpenedWithLDoesNotAlsoChangeThePage() async {
        store.fils = []
        store.activeID = nil
        store.beginOnboardingTasks()
        store.editURL()
        store.coucheQuery = "lemonde.fr"
        store.runSelected()
        await advance(to: .changePage)
        try? await Task.sleep(for: .milliseconds(900))
        #expect(store.onboardingStep == .changePage)
    }

    @Test func anOpenSidebarIsTheSidebarStepToo() {
        let open = OnboardingScene(layer: nil, sidebarPinned: true)
        #expect(OnboardingStep.sidebar.keys(open) == ["⌘", "S"])
        #expect(OnboardingStep.sidebar.title(open) == "Ta barre latérale est ouverte")
        #expect(OnboardingStep.sidebar.pointerSymbol(OnboardingScene(layer: nil, sidebarPinned: false)) == "sidebar.left")
    }

    @Test func helpInLFindsTheTourAgain() {
        store.editURL()
        store.coucheQuery = "aide"
        #expect(store.coucheRows.first?.id == "tour")
    }

    @Test func noCardSuggestsK() {
        let scenes = [nil, CoucheMode.normal, .newFil].flatMap { layer in
            ["", "https://lemonde.fr"].map { OnboardingScene(layer: layer, query: $0) }
        }
        for step in OnboardingStep.allCases {
            for scene in scenes {
                let text = [step.title(scene), step.detail(scene), step.gesture(scene) ?? ""] + step.keys(scene)
                #expect(!text.joined(separator: " ").contains("⌘K") && !step.keys(scene).contains("K"), "\(step)")
            }
        }
    }

    @Test func noCardSpeaksOfFils() {
        let scenes = [nil, CoucheMode.normal, .newFil].flatMap { layer in
            [false, true].map { OnboardingScene(layer: layer, sidebarPinned: $0) }
        }
        for step in OnboardingStep.allCases {
            for scene in scenes {
                let text = [step.title(scene), step.detail(scene), step.gesture(scene) ?? ""].joined(separator: " ").lowercased()
                #expect(text.range(of: #"\bfils?\b"#, options: .regularExpression) == nil, "\(step): \(text)")
            }
        }
    }
}
