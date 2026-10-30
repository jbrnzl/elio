import Foundation

// Reads Arc's sidebar (spaces, pinned tabs, folders, favorites) without touching it.
struct ArcImport {
    struct Tab {
        let title: String
        let url: URL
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
            let title = (item["title"] as? String) ?? (tab["savedTitle"] as? String) ?? url.host() ?? raw
            return Tab(title: title, url: url)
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
            let icon = (space["customInfo"] as? [String: Any])?["iconType"] as? [String: Any]
            let profile = ((space["profile"] as? [String: Any])?["custom"] as? [String: Any])
                .flatMap { ($0["_0"] as? [String: Any])?["directoryBasename"] as? String }
            result.spaces.append(ArcSpace(name: space["title"] as? String ?? "Espace",
                                          emoji: icon?["emoji_v2"] as? String,
                                          profile: profile,
                                          entries: entries(in: containerIDs[p + 1])))
        }
        for case let containerID as String in main["topAppsContainerIDs"] as? [Any] ?? [] {
            result.favorites += children(containerID).flatMap(tabs(in:))
        }
        return result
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

        var addedPins = 0
        var addedSpaces = 0
        for arcSpace in arc.spaces {
            let spaceIndex: Int
            if let existing = spaces.firstIndex(where: { $0.name == arcSpace.name }) {
                spaceIndex = existing
            } else {
                let profileID = arcSpace.profile.map { key in
                    profileIDs[key] ?? { let id = UUID(); profileIDs[key] = id; return id }()
                }
                spaces.append(Space(name: arcSpace.name, emoji: arcSpace.emoji, profileID: profileID))
                spaceIndex = spaces.count - 1
                addedSpaces += 1
            }
            let spaceID = spaces[spaceIndex].id
            let known = Set(fils.filter { $0.spaceID == spaceID && $0.kind == .pin }.compactMap(\.homeURL))

            func makePin(_ tab: ArcImport.Tab, folder: UUID?) -> UUID? {
                guard !known.contains(tab.url) else { return nil }
                let pin = Fil(title: tab.title, currentURL: tab.url, kind: .pin, spaceID: spaceID, folderID: folder, homeURL: tab.url)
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
        let knownFavorites = Set(favorites.compactMap(\.homeURL))
        for tab in arc.favorites where !knownFavorites.contains(tab.url) {
            fils.append(Fil(title: tab.title, currentURL: tab.url, kind: .pin, homeURL: tab.url, isFavorite: true))
            addedPins += 1
        }
        save()
        sidebarPinned = true
        if addedPins == 0 && addedSpaces == 0 {
            showToast("Tout ton Arc est déjà dans Trame.")
        } else {
            showToast("Importé depuis Arc : \(Self.count(addedSpaces, "espace")), \(Self.count(addedPins, "épingle")).")
        }
    }
}
