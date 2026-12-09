import Foundation
import SwiftUI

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
    // A favorite shows in every space; otherwise only in its own.
    var everywhere = false
    var archived = false
    // A fil shows its page's title, unless the user renamed it.
    var renamed = false
    var lastActiveAt: Date?
    // A pin a live folder keeps up to date (the pull request's address); nil for everything the user placed.
    var sourceKey: String?
    // The title of the page the pin keeps, which it takes back when the user closes it.
    var homeTitle: String?
}

extension Fil {
    var inEverySpace: Bool { isFavorite && everywhere }

    mutating func follow(pageTitle: String) {
        if !renamed && sourceKey == nil { title = pageTitle }
    }

    enum CodingKeys: String, CodingKey {
        case id, title, visits, currentURL, updatedAt, kind, spaceID, folderID, homeURL, isFavorite, everywhere, archived, renamed, lastActiveAt, sourceKey, homeTitle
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
        // Favorites from before spaces had their own stay in every space.
        everywhere = try c.decodeIfPresent(Bool.self, forKey: .everywhere) ?? isFavorite
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        renamed = try c.decodeIfPresent(Bool.self, forKey: .renamed) ?? false
        lastActiveAt = try c.decodeIfPresent(Date.self, forKey: .lastActiveAt)
        sourceKey = try c.decodeIfPresent(String.self, forKey: .sourceKey)
        homeTitle = try c.decodeIfPresent(String.self, forKey: .homeTitle)
        if !renamed, sourceKey == nil, let page = visits.last(where: { $0.url == currentURL })?.title, !page.isEmpty { title = page }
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
    var color: SpaceColor?
    var theme: SpaceTheme?

    var tint: Color? { color?.color ?? theme?.colors.first?.color }
}

// A background brought from Arc: one color or a gradient, how strong it is, and its grain.
struct SpaceTheme: Codable, Hashable {
    var colors: [SpaceColor]
    var intensity = 1.0
    var grain = 0.0
    // The plain background Arc puts under it in each appearance.
    var light: SpaceColor?
    var dark: SpaceColor?
}

struct SpaceColor: Codable, Hashable {
    var red: Double
    var green: Double
    var blue: Double

    var color: Color { Color(red: red, green: green, blue: blue) }

    static let presets: [(String, SpaceColor)] = [
        ("Lavande", SpaceColor(red: 0.62, green: 0.52, blue: 0.97)),
        ("Bleu", SpaceColor(red: 0.36, green: 0.62, blue: 0.96)),
        ("Menthe", SpaceColor(red: 0.30, green: 0.75, blue: 0.62)),
        ("Vert", SpaceColor(red: 0.45, green: 0.74, blue: 0.36)),
        ("Ambre", SpaceColor(red: 0.96, green: 0.70, blue: 0.25)),
        ("Corail", SpaceColor(red: 0.96, green: 0.48, blue: 0.40)),
        ("Rose", SpaceColor(red: 0.93, green: 0.45, blue: 0.70)),
        ("Graphite", SpaceColor(red: 0.50, green: 0.52, blue: 0.56)),
    ]
}

struct Folder: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var spaceID: UUID
    var isOpen = false
    // A live folder fills itself: today, with the user's GitHub pull requests.
    var source: FolderSource?
}

enum FolderSource: Codable, Hashable {
    // `scope`: an organization (« acme ») or repositories (« acme/web, acme/api »).
    case githubPRs(scope: String)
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
    case visitInNewFil(Visit)
    case fil(UUID)
    case fils
    case frise
    case ask(String)
    case summarize
    case reader
    case tour
    case feedback(FeedbackKind)
    case defaultBrowser
    case searchEngine(String)
    case importArc
    case toggleBlocking
    case clearSiteData
    case clearCache
    case clearBrowsingData
    case bang(Bang)
    case split
    case duplicate
    case pictureInPicture
    case reopenSession
    case privateWindow
}

struct Toast: Identifiable {
    let id = UUID()
    let text: String
    var actionTitle: String?
    var action: (@MainActor () -> Void)?
}

struct CoucheCompletion: Equatable {
    let typed: String
    let suffix: String
    var full: String { typed + suffix }
}

struct CoucheRow: Identifiable {
    let id: String
    let icon: String
    let title: String
    var detail: String?
    var badge: String?
    let action: CoucheAction
    var site: URL? = nil
}
