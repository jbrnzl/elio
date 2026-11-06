import AppKit
import CommonCrypto
import Foundation
import Security
import SQLite3

// Another browser installed on this Mac that Elio can take bookmarks and site logins from.
struct BrowserSource: Identifiable, Hashable {
    enum Engine: Hashable {
        case chromium(service: String, account: String)
        case firefox
        case safari
    }

    let id: String
    let name: String
    let engine: Engine
    let profile: URL
}

enum BrowserImport {
    private static let support = URL.applicationSupportDirectory

    static func available() -> [BrowserSource] {
        var sources: [BrowserSource] = []
        let chromium: [(String, String, String, String, String, String)] = [
            ("arc", "Arc", "Arc/User Data", "Arc Safe Storage", "Arc", "company.thebrowser.Browser"),
            ("chrome", "Chrome", "Google/Chrome", "Chrome Safe Storage", "Chrome", "com.google.Chrome"),
            ("dia", "Dia", "Dia/User Data", "Dia Safe Storage", "Dia", "company.thebrowser.dia"),
            ("brave", "Brave", "BraveSoftware/Brave-Browser", "Brave Safe Storage", "Brave", "com.brave.Browser"),
            ("edge", "Edge", "Microsoft Edge", "Microsoft Edge Safe Storage", "Microsoft Edge", "com.microsoft.edgemac"),
        ]
        let files = FileManager.default
        // A browser macOS keeps Elio out of still shows up, at its default profile, so the import can ask for access.
        for (id, name, folder, service, account, bundleID) in chromium {
            let root = support.appending(path: folder)
            guard files.fileExists(atPath: root.path) else { continue }
            let listable = (try? files.contentsOfDirectory(atPath: root.path)) != nil
            let found = latestProfile(in: root, marker: "Cookies")
            // No profile in sight, and either readable or the browser is gone: nothing to take.
            if found == nil && (listable || NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) == nil) { continue }
            let profile = found ?? root.appending(path: "Default")
            sources.append(BrowserSource(id: id, name: name, engine: .chromium(service: service, account: account), profile: profile))
        }
        for (id, name, folder) in [("firefox", "Firefox", "Firefox/Profiles"), ("zen", "Zen", "Zen/Profiles")] {
            if let profile = latestProfile(in: support.appending(path: folder), marker: "places.sqlite") {
                sources.append(BrowserSource(id: id, name: name, engine: .firefox, profile: profile))
            }
        }
        let safari = files.homeDirectoryForCurrentUser.appending(path: "Library/Safari")
        if files.fileExists(atPath: safari.appending(path: "Bookmarks.plist").path) {
            sources.append(BrowserSource(id: "safari", name: "Safari", engine: .safari, profile: safari))
        }
        return sources
    }

    // macOS protects some browsers' data until Elio has Full Disk Access.
    static func canRead(_ source: BrowserSource) -> Bool {
        let file = switch source.engine {
        case .chromium: source.profile.appending(path: "Cookies")
        case .firefox: source.profile.appending(path: "places.sqlite")
        case .safari: source.profile.appending(path: "Bookmarks.plist")
        }
        return FileManager.default.isReadableFile(atPath: file.path)
    }

    // The profile the browser was used with most recently.
    private static func latestProfile(in root: URL, marker: String) -> URL? {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: root.path) else { return nil }
        return names.map { root.appending(path: $0) }
            .compactMap { dir -> (URL, Date)? in
                let file = dir.appending(path: marker)
                guard let date = (try? files.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return nil }
                return (dir, date)
            }
            .max { $0.1 < $1.1 }?.0
    }

    // MARK: Bookmarks

    static func bookmarks(from source: BrowserSource) -> [ArcImport.Entry] {
        switch source.engine {
        case .chromium: chromiumBookmarks(source.profile.appending(path: "Bookmarks"))
        case .firefox: firefoxBookmarks(source.profile)
        case .safari: safariBookmarks(source.profile.appending(path: "Bookmarks.plist"))
        }
    }

    private static func chromiumBookmarks(_ file: URL) -> [ArcImport.Entry] {
        guard let data = try? Data(contentsOf: file),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let roots = root["roots"] as? [String: Any] else { return [] }

        func tabs(_ node: [String: Any]) -> [ArcImport.Tab] {
            if node["type"] as? String == "url" {
                guard let raw = node["url"] as? String, let url = URL(string: raw) else { return [] }
                return [ArcImport.Tab(title: node["name"] as? String ?? raw, url: url)]
            }
            return (node["children"] as? [[String: Any]] ?? []).flatMap(tabs)
        }

        func entries(_ node: [String: Any]?) -> [ArcImport.Entry] {
            (node?["children"] as? [[String: Any]] ?? []).compactMap { child in
                if child["type"] as? String == "folder" {
                    let inside = tabs(child)
                    return inside.isEmpty ? nil : .folder(child["name"] as? String ?? "Dossier", inside)
                }
                return tabs(child).first.map { .tab($0) }
            }
        }

        var result = entries(roots["bookmark_bar"] as? [String: Any])
        let other = (roots["other"] as? [String: Any]).map(tabs) ?? []
        if !other.isEmpty { result.append(.folder("Autres favoris", other)) }
        return result
    }

    private static func firefoxBookmarks(_ profile: URL) -> [ArcImport.Entry] {
        guard let db = SQLiteCopy(profile.appending(path: "places.sqlite")) else { return [] }
        struct Item { let id: Int64; let parent: Int64; let type: Int32; let title: String; let url: String? }
        let items = db.rows("""
            SELECT b.id, b.parent, b.type, COALESCE(b.title, ''), p.url FROM moz_bookmarks b
            LEFT JOIN moz_places p ON b.fk = p.id ORDER BY b.parent, b.position
            """) { row in Item(id: row.int(0), parent: row.int(1), type: Int32(row.int(2)), title: row.text(3) ?? "", url: row.text(4)) }
        guard let toolbar = db.rows("SELECT id FROM moz_bookmarks WHERE guid = 'toolbar_____'", { $0.int(0) }).first else { return [] }
        let children = Dictionary(grouping: items, by: \.parent)

        func tab(_ item: Item) -> ArcImport.Tab? {
            guard let raw = item.url, raw.hasPrefix("http"), let url = URL(string: raw) else { return nil }
            return ArcImport.Tab(title: item.title.isEmpty ? (url.host() ?? raw) : item.title, url: url)
        }
        func tabs(in folder: Int64) -> [ArcImport.Tab] {
            (children[folder] ?? []).flatMap { $0.type == 2 ? tabs(in: $0.id) : [tab($0)].compactMap { $0 } }
        }
        return (children[toolbar] ?? []).compactMap { item in
            if item.type == 2 {
                let inside = tabs(in: item.id)
                return inside.isEmpty ? nil : .folder(item.title.isEmpty ? "Dossier" : item.title, inside)
            }
            return tab(item).map { .tab($0) }
        }
    }

    private static func safariBookmarks(_ file: URL) -> [ArcImport.Entry] {
        guard let data = try? Data(contentsOf: file),
              let root = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return [] }

        func tabs(_ node: [String: Any]) -> [ArcImport.Tab] {
            if let raw = node["URLString"] as? String, let url = URL(string: raw), raw.hasPrefix("http") {
                let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? url.host() ?? raw
                return [ArcImport.Tab(title: title, url: url)]
            }
            return (node["Children"] as? [[String: Any]] ?? []).flatMap(tabs)
        }

        let lists = root["Children"] as? [[String: Any]] ?? []
        let bar = lists.first { $0["Title"] as? String == "BookmarksBar" }
        let menu = lists.first { $0["Title"] as? String == "BookmarksMenu" }
        var result: [ArcImport.Entry] = (bar?["Children"] as? [[String: Any]] ?? []).compactMap { child in
            if child["WebBookmarkType"] as? String == "WebBookmarkTypeList" {
                let inside = tabs(child)
                return inside.isEmpty ? nil : .folder(child["Title"] as? String ?? "Dossier", inside)
            }
            return tabs(child).first.map { .tab($0) }
        }
        let menuTabs = menu.map(tabs) ?? []
        if !menuTabs.isEmpty { result.append(.folder("Menu des favoris", menuTabs)) }
        return result
    }

    // MARK: Site logins (cookies)

    static func cookies(from source: BrowserSource) -> [HTTPCookie] {
        switch source.engine {
        case .chromium(let service, let account): chromiumCookies(source.profile.appending(path: "Cookies"), service: service, account: account)
        case .firefox: firefoxCookies(source.profile.appending(path: "cookies.sqlite"))
        case .safari: []
        }
    }

    // Chromium encrypts cookie values with a key it keeps in the login keychain; macOS asks before handing it over.
    private static func chromiumCookies(_ file: URL, service: String, account: String) -> [HTTPCookie] {
        guard let db = SQLiteCopy(file), let password = keychainPassword(service: service, account: account),
              let key = derivedKey(password) else { return [] }
        let version = db.rows("SELECT value FROM meta WHERE key = 'version'") { Int($0.text(0) ?? "") ?? 0 }.first ?? 0
        return db.rows("SELECT host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly FROM cookies") { row -> HTTPCookie? in
            var value = row.text(2) ?? ""
            if value.isEmpty, let encrypted = row.blob(3), encrypted.count > 3 {
                guard var plain = decrypt(encrypted.dropFirst(3), key: key) else { return nil }
                // Since cookie database version 24 the value starts with a hash of the domain.
                if version >= 24, plain.count >= 32 { plain = plain.dropFirst(32) }
                guard let text = String(data: plain, encoding: .utf8) else { return nil }
                value = text
            }
            let microseconds = row.int(5)
            let expires = microseconds > 0 ? Date(timeIntervalSince1970: Double(microseconds) / 1_000_000 - 11_644_473_600) : nil
            return cookie(domain: row.text(0), name: row.text(1), value: value, path: row.text(4),
                          expires: expires, secure: row.int(6) != 0, httpOnly: row.int(7) != 0)
        }.compactMap { $0 }
    }

    private static func firefoxCookies(_ file: URL) -> [HTTPCookie] {
        guard let db = SQLiteCopy(file) else { return [] }
        return db.rows("SELECT host, name, value, path, expiry, isSecure, isHttpOnly FROM moz_cookies") { row -> HTTPCookie? in
            let raw = Double(row.int(4))
            // Recent versions store milliseconds, older ones seconds.
            let expires = raw > 0 ? Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw) : nil
            return cookie(domain: row.text(0), name: row.text(1), value: row.text(2) ?? "", path: row.text(3),
                          expires: expires, secure: row.int(5) != 0, httpOnly: row.int(6) != 0)
        }.compactMap { $0 }
    }

    private static func cookie(domain: String?, name: String?, value: String, path: String?, expires: Date?, secure: Bool, httpOnly: Bool) -> HTTPCookie? {
        guard let domain, let name, !name.isEmpty else { return nil }
        if let expires, expires < .now { return nil }
        var properties: [HTTPCookiePropertyKey: Any] = [.domain: domain, .name: name, .value: value, .path: path ?? "/"]
        if let expires { properties[.expires] = expires }
        if secure { properties[.secure] = "TRUE" }
        if httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        return HTTPCookie(properties: properties)
    }

    // How many passwords and signed-in sites there are, read without the keychain key.
    static func loginCounts(from source: BrowserSource) -> (passwords: Int, sites: Int) {
        guard case .chromium = source.engine else { return (0, 0) }
        let passwords = SQLiteCopy(source.profile.appending(path: "Login Data"))?
            .rows("SELECT COUNT(*) FROM logins WHERE blacklisted_by_user = 0") { Int($0.int(0)) }.first ?? 0
        let sites = SQLiteCopy(source.profile.appending(path: "Cookies"))?
            .rows("SELECT COUNT(DISTINCT LTRIM(host_key, '.')) FROM cookies") { Int($0.int(0)) }.first ?? 0
        return (passwords, sites)
    }

    // MARK: Passwords

    struct SavedLogin {
        let server: String
        let account: String
        let password: String
    }

    // Chromium keeps saved passwords encrypted with the same keychain key as its cookies.
    static func passwords(from source: BrowserSource) -> [SavedLogin] {
        guard case .chromium(let service, let account) = source.engine,
              let db = SQLiteCopy(source.profile.appending(path: "Login Data")),
              let secret = keychainPassword(service: service, account: account), let key = derivedKey(secret) else { return [] }
        return db.rows("SELECT origin_url, username_value, password_value FROM logins WHERE blacklisted_by_user = 0") { row -> SavedLogin? in
            guard let origin = row.text(0).flatMap(URL.init(string:)), let server = origin.host(),
                  let encrypted = row.blob(2), encrypted.count > 3,
                  let plain = decrypt(encrypted.dropFirst(3), key: key),
                  let password = String(data: plain, encoding: .utf8), !password.isEmpty else { return nil }
            return SavedLogin(server: server, account: row.text(1) ?? "", password: password)
        }.compactMap { $0 }
    }

    private static func keychainPassword(service: String, account: String) -> Data? {
        guard Keychain.allowed() else { return nil }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func derivedKey(_ password: Data) -> Data? {
        var key = Data(count: kCCKeySizeAES128)
        let salt = Array("saltysalt".utf8)
        let status = key.withUnsafeMutableBytes { keyBytes in
            password.withUnsafeBytes { passwordBytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes.baseAddress?.assumingMemoryBound(to: CChar.self), password.count,
                                     salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                                     keyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), kCCKeySizeAES128)
            }
        }
        return status == kCCSuccess ? key : nil
    }

    private static func decrypt(_ data: Data, key: Data) -> Data? {
        let iv = Data(repeating: 0x20, count: kCCBlockSizeAES128)
        var output = Data(count: data.count + kCCBlockSizeAES128)
        var length = 0
        let capacity = output.count
        let status = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                keyBytes.baseAddress, key.count, ivBytes.baseAddress,
                                input.baseAddress, data.count, out.baseAddress, capacity, &length)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return output.prefix(length)
    }
}

// Reads a copy of a browser database, which the browser may be holding open.
private final class SQLiteCopy {
    private var db: OpaquePointer?
    private let folder: URL

    struct Row {
        let statement: OpaquePointer?
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func text(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
        func blob(_ i: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(statement, i) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, i)))
        }
    }

    init?(_ file: URL) {
        let files = FileManager.default
        folder = files.temporaryDirectory.appending(path: UUID().uuidString)
        guard (try? files.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        let copy = folder.appending(path: file.lastPathComponent)
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: file.path + suffix)
            if files.fileExists(atPath: source.path) { try? files.copyItem(at: source, to: URL(fileURLWithPath: copy.path + suffix)) }
        }
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            try? files.removeItem(at: folder)
            return nil
        }
    }

    deinit {
        sqlite3_close(db)
        try? FileManager.default.removeItem(at: folder)
    }

    func rows<T>(_ sql: String, _ map: (Row) -> T) -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var result: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW { result.append(map(Row(statement: statement))) }
        return result
    }
}
