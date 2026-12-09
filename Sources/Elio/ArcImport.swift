import AppKit
import Foundation
import WebKit

// Reads Arc's sidebar (spaces, pinned tabs, folders, favorites) without touching it.
struct ArcImport {
    struct Tab {
        let title: String
        let url: URL
        var renamed = false
    }

    enum Entry {
        case tab(Tab)
        case folder(String, [Tab])
    }

    struct ArcSpace {
        let name: String
        let emoji: String?
        let profile: String?
        let entries: [Entry]
        var color: SpaceColor? = nil
        var theme: SpaceTheme? = nil
    }

    var spaces: [ArcSpace] = []
    var favorites: [Tab] = []

    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Arc/StorableSidebar.json")
    }

    enum Failure: Error {
        case missing, unreadable
    }

    static func read() throws -> ArcImport {
        guard let data = try? Data(contentsOf: fileURL) else { throw Failure.missing }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> ArcImport {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sidebar = root["sidebar"] as? [String: Any],
              let containers = sidebar["containers"] as? [[String: Any]],
              let main = containers.first(where: { $0["spaces"] != nil }) else { throw Failure.unreadable }

        let rawItems = (main["items"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        let items = Dictionary(rawItems.compactMap { item in (item["id"] as? String).map { ($0, item) } }, uniquingKeysWith: { a, _ in a })

        func children(_ id: String) -> [[String: Any]] {
            (items[id]?["childrenIds"] as? [String] ?? []).compactMap { items[$0] }
        }

        func tab(_ item: [String: Any]) -> Tab? {
            guard let data = item["data"] as? [String: Any], let tab = data["tab"] as? [String: Any],
                  let raw = tab["savedURL"] as? String, let url = URL(string: raw) else { return nil }
            // Arc leaves an item's title null until the user names it; savedTitle is the page's own title.
            let saved = tab["savedTitle"] as? String
            let named = (item["title"] as? String).flatMap { $0.isEmpty || $0 == saved ? nil : $0 }
            return Tab(title: named ?? saved ?? url.host() ?? raw, url: url, renamed: named != nil)
        }

        // Folders are flattened to one level; split views contribute their tabs.
        func tabs(in item: [String: Any]) -> [Tab] {
            if let single = tab(item) { return [single] }
            guard let id = item["id"] as? String else { return [] }
            return children(id).flatMap(tabs(in:))
        }

        func entries(in containerID: String) -> [Entry] {
            children(containerID).compactMap { item in
                let data = item["data"] as? [String: Any] ?? [:]
                if data["list"] != nil {
                    return .folder((item["title"] as? String) ?? "Dossier", tabs(in: item))
                }
                if let single = tab(item) { return .tab(single) }
                let nested = tabs(in: item)
                return nested.isEmpty ? nil : .folder("Vue scindée", nested)
            }
        }

        var result = ArcImport()
        for case let space as [String: Any] in main["spaces"] as? [Any] ?? [] {
            let containerIDs = space["containerIDs"] as? [String] ?? []
            guard let p = containerIDs.firstIndex(of: "pinned"), containerIDs.indices.contains(p + 1) else { continue }
            let info = space["customInfo"] as? [String: Any] ?? [:]
            let icon = info["iconType"] as? [String: Any]
            let windowTheme = info["windowTheme"] as? [String: Any]
            let tone = ((windowTheme?["primaryColorPalette"] as? [String: Any])?["midTone"]) as? [String: Any]
            let theme = windowTheme.flatMap(Self.theme(from:))
            let color = theme?.colors.first ?? tone.flatMap(Self.color(from:))
            let profile = ((space["profile"] as? [String: Any])?["custom"] as? [String: Any])
                .flatMap { ($0["_0"] as? [String: Any])?["directoryBasename"] as? String }
            result.spaces.append(ArcSpace(name: space["title"] as? String ?? "Espace",
                                          emoji: icon?["emoji_v2"] as? String,
                                          profile: profile,
                                          entries: entries(in: containerIDs[p + 1]), color: color, theme: theme))
        }
        for case let containerID as String in main["topAppsContainerIDs"] as? [Any] ?? [] {
            result.favorites += children(containerID).flatMap(tabs(in:))
        }
        return result
    }

    // Arc's colors are extended sRGB: clamp them back into the visible range.
    static func color(from raw: [String: Any]) -> SpaceColor? {
        guard (raw["alpha"] as? Double ?? 1) > 0 else { return nil }
        let channel = { (key: String) in min(max(raw[key] as? Double ?? 0, 0), 1) }
        return SpaceColor(red: channel("red"), green: channel("green"), blue: channel("blue"))
    }

    // The sidebar background Arc draws: a single color or a gradient, its intensity and its grain.
    static func theme(from windowTheme: [String: Any]) -> SpaceTheme? {
        func value(_ object: Any?, _ key: String) -> [String: Any]? {
            ((object as? [String: Any])?[key] as? [String: Any])
        }
        let background = value(value(value(value(value(value(windowTheme, "background"), "single"), "_0"), "style"), "color"), "_0")
        let fill = value(value(background, "blendedSingleColor"), "_0") ?? value(value(background, "blendedGradient"), "_0")
        guard let fill else { return nil }
        let raw = (fill["color"].map { [$0] } ?? []) + (fill["baseColors"] as? [Any] ?? []) + (fill["overlayColors"] as? [Any] ?? [])
        let colors = raw.compactMap { ($0 as? [String: Any]).flatMap(color(from:)) }
        guard !colors.isEmpty else { return nil }
        let modifiers = fill["modifiers"] as? [String: Any]
        let appearances = value(value(windowTheme, "semanticColorPalette"), "appearanceBased")
        return SpaceTheme(colors: colors,
                          intensity: min(max(modifiers?["intensityFactor"] as? Double ?? 1, 0), 1),
                          grain: min(max(modifiers?["noiseFactor"] as? Double ?? 0, 0), 1),
                          light: value(value(appearances, "light"), "background").flatMap(color(from:)),
                          dark: value(value(appearances, "dark"), "background").flatMap(color(from:)))
    }
}

extension Store {
    func importFromArc() {
        let arc: ArcImport
        do {
            arc = try ArcImport.read()
        } catch ArcImport.Failure.missing {
            showToast("Je ne trouve pas les données d’Arc sur ce Mac.")
            return
        } catch {
            showToast("Les données d’Arc ont un format que je ne sais pas lire.")
            return
        }
        let added = importSidebar(arc)
        if added.pins == 0 && added.spaces == 0 {
            showToast("Tout ton Arc est déjà dans Elio.")
        } else {
            showToast("Importé depuis Arc : \(Self.count(added.spaces, "espace")), \(Self.count(added.pins, "épingle")).")
        }
    }

    // Spaces, folders, pins and favorites from another browser; what Elio already has is skipped.
    @discardableResult
    func importSidebar(_ arc: ArcImport) -> (spaces: Int, pins: Int) {
        var addedPins = 0
        var addedSpaces = 0
        for arcSpace in arc.spaces {
            let spaceIndex: Int
            if let existing = spaces.firstIndex(where: { $0.name == arcSpace.name }) {
                spaceIndex = existing
                // Arc's look wins over the one the space had in Elio.
                if arcSpace.theme != nil {
                    spaces[existing].emoji = arcSpace.emoji
                    spaces[existing].color = arcSpace.color
                    spaces[existing].theme = arcSpace.theme
                }
            } else {
                let profileID = arcSpace.profile.map { key in
                    profileIDs[key] ?? { let id = UUID(); profileIDs[key] = id; return id }()
                }
                spaces.append(Space(name: arcSpace.name, emoji: arcSpace.emoji, profileID: profileID, color: arcSpace.color, theme: arcSpace.theme))
                spaceIndex = spaces.count - 1
                addedSpaces += 1
            }
            let spaceID = spaces[spaceIndex].id
            let known = Set(fils.filter { $0.spaceID == spaceID && $0.kind == .pin }.compactMap(\.homeURL))

            func makePin(_ tab: ArcImport.Tab, folder: UUID?) -> UUID? {
                guard !known.contains(tab.url) else { return nil }
                var pin = Fil(title: tab.title, currentURL: tab.url, kind: .pin, spaceID: spaceID, folderID: folder, homeURL: tab.url)
                pin.renamed = tab.renamed
                pin.homeTitle = tab.title
                fils.append(pin)
                addedPins += 1
                return pin.id
            }

            for entry in arcSpace.entries {
                switch entry {
                case .tab(let tab):
                    if let id = makePin(tab, folder: nil) { spaces[spaceIndex].layout.append(id) }
                case .folder(let name, let tabs):
                    let folder = folders.first { $0.spaceID == spaceID && $0.name == name } ?? {
                        let created = Folder(name: name, spaceID: spaceID)
                        folders.append(created)
                        spaces[spaceIndex].layout.append(created.id)
                        return created
                    }()
                    for tab in tabs { _ = makePin(tab, folder: folder.id) }
                }
            }
        }
        let knownFavorites = Set(fils.filter(\.isFavorite).compactMap(\.homeURL))
        for tab in arc.favorites where !knownFavorites.contains(tab.url) {
            var favorite = Fil(title: tab.title, currentURL: tab.url, kind: .pin, homeURL: tab.url, isFavorite: true, everywhere: true)
            favorite.renamed = tab.renamed
            favorite.homeTitle = tab.title
            fils.append(favorite)
            addedPins += 1
        }
        save()
        if addedPins > 0 { sidebarPinned = true }
        return (addedSpaces, addedPins)
    }

    // Everything from Arc: spaces and pins, passwords and site logins.
    func importArc() async {
        if refusedInPrivate() { return }
        if let arc = BrowserImport.available().first(where: { $0.id == "arc" }) {
            await importFrom(arc)
        } else {
            importFromArc()
        }
    }

    // Bookmarks (Arc's sidebar for Arc) and site logins, so sites stay signed in.
    func importFrom(_ source: BrowserSource) async {
        if refusedInPrivate() { return }
        guard BrowserImport.canRead(source) else {
            let alert = NSAlert()
            alert.messageText = "Elio a besoin d’un accès pour lire \(source.name)"
            alert.informativeText = "macOS protège les données de \(source.name). Dans Réglages Système, active Elio dans « Accès complet au disque », rouvre Elio, puis relance l’import."
            alert.addButton(withTitle: "Ouvrir les Réglages")
            alert.addButton(withTitle: "Annuler")
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        showToast("Import depuis \(source.name)…")
        var added = (spaces: 0, pins: 0)
        if source.id == "arc", let arc = try? ArcImport.read() {
            added = importSidebar(arc)
        } else {
            let entries = BrowserImport.bookmarks(from: source)
            if !entries.isEmpty {
                added = importSidebar(ArcImport(spaces: [ArcImport.ArcSpace(name: source.name, emoji: nil, profile: nil, entries: entries)]))
            }
        }
        let cookies = await Task.detached { BrowserImport.cookies(from: source) }.value
        let logins = await Task.detached { BrowserImport.passwords(from: source) }.value
        for login in logins { PasswordVault.save(server: login.server, account: login.account, password: login.password) }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in cookies { await store.setCookie(cookie) }
        let sites = Set(cookies.map { $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }).count
        var parts: [String] = []
        if added.pins > 0 { parts.append(Self.count(added.pins, "favori")) }
        if sites > 0 { parts.append("tes connexions à \(Self.count(sites, "site"))") }
        if !logins.isEmpty { parts.append(logins.count == 1 ? "1 mot de passe" : "\(logins.count) mots de passe") }
        showToast(parts.isEmpty ? "Rien de nouveau à importer depuis \(source.name)." : "Importé depuis \(source.name) : " + parts.joined(separator: " et ") + ".")
    }
}
