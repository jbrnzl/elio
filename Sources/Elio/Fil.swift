import Foundation

struct Visit: Codable, Hashable, Identifiable {
    var id = UUID()
    var url: URL
    var title: String
    var date: Date
}

// A thread is a task with a beginning and an end; a pin is a place you keep (Gmail, Notion…).
// Both share the same machinery: web view, snapshots, history.
struct Fil: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case thread, pin }

    var id = UUID()
    var title: String
    var visits: [Visit] = []
    var currentURL: URL?
    var updatedAt = Date()
    var kind = Kind.thread
    var spaceID: UUID?
    var folderID: UUID?
    var homeURL: URL?
    var isFavorite = false
    var archived = false
}

extension Fil {
    enum CodingKeys: String, CodingKey {
        case id, title, visits, currentURL, updatedAt, kind, spaceID, folderID, homeURL, isFavorite, archived
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        visits = try c.decodeIfPresent([Visit].self, forKey: .visits) ?? []
        currentURL = try c.decodeIfPresent(URL.self, forKey: .currentURL)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .now
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .thread
        spaceID = try c.decodeIfPresent(UUID.self, forKey: .spaceID)
        folderID = try c.decodeIfPresent(UUID.self, forKey: .folderID)
        homeURL = try c.decodeIfPresent(URL.self, forKey: .homeURL)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
    }
}

struct Space: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var emoji: String?
    // nil: the shared default profile. Otherwise a separate WebKit data store (cookies, logins).
    var profileID: UUID?
    // Top-level sidebar order: pin and folder ids.
    var layout: [UUID] = []
    var lastActiveID: UUID?
}

struct Folder: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var spaceID: UUID
    var isOpen = true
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
    case importArc
    case bang(Bang)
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
