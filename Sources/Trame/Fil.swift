import Foundation

struct Visit: Codable, Hashable, Identifiable {
    var id = UUID()
    var url: URL
    var title: String
    var date: Date
}

struct Fil: Codable, Hashable, Identifiable {
    var id = UUID()
    var title: String
    var visits: [Visit] = []
    var currentURL: URL?
    var updatedAt = Date()
}

struct HistoryEntry: Codable, Hashable, Identifiable {
    var id = UUID()
    var filID: UUID
    var url: URL
    var title: String
    var date: Date
}

enum CoucheMode {
    case normal, newFil
}

enum CoucheAction {
    case open(String)
    case newFil(String)
    case visit(Visit, UUID)
    case fil(UUID)
    case fils
    case frise
    case ask(String)
    case summarize
    case tour
    case defaultBrowser
    case searchEngine(String)
}

struct Toast: Identifiable {
    let id = UUID()
    let text: String
    var actionTitle: String?
    var action: (@MainActor () -> Void)?
}

struct CoucheRow: Identifiable {
    let id: String
    let icon: String
    let title: String
    var detail: String?
    var badge: String?
    let action: CoucheAction
}
