import CryptoKit
import Foundation
import Security
import WebKit

// Session cookies (no expiry date) die with WebKit's network process. Elio keeps them across relaunches, like Chrome,
// sealed with a key that lives in the login keychain.
@MainActor
final class SessionCookies: NSObject, WKHTTPCookieStoreObserver {
    private let cookies: WKHTTPCookieStore
    private let file: URL
    private let key: SymmetricKey?
    private var pending: Task<Void, Never>?
    private(set) var restored: Task<Void, Never>?

    init(cookies: WKHTTPCookieStore, file: URL, key: SymmetricKey? = SessionCookies.keychainKey()) {
        self.cookies = cookies
        self.file = file
        self.key = key
        super.init()
        restored = Task {
            await restore()
            cookies.add(self)
        }
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor in self.scheduleSave() }
    }

    private func scheduleSave() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await save()
        }
    }

    func save() async {
        guard let key else { return }
        let list = await cookies.allCookies().filter(\.isSessionOnly).compactMap { $0.properties.map(Self.storable) }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0),
              let sealed = try? AES.GCM.seal(data, using: key).combined else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? sealed.write(to: file, options: .atomic)
    }

    private func restore() async {
        guard let key, let sealed = try? Data(contentsOf: file), let box = try? AES.GCM.SealedBox(combined: sealed),
              let data = try? AES.GCM.open(box, using: key),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return }
        for item in list {
            let properties = Dictionary(uniqueKeysWithValues: item.map { (HTTPCookiePropertyKey($0.key), $0.value) })
            if let cookie = HTTPCookie(properties: properties) { await cookies.setCookie(cookie) }
        }
    }

    private static func storable(_ properties: [HTTPCookiePropertyKey: Any]) -> [String: Any] {
        properties.reduce(into: [:]) { result, entry in
            switch entry.value {
            case let url as URL: result[entry.key.rawValue] = url.absoluteString
            case is String, is NSNumber, is Date: result[entry.key.rawValue] = entry.value
            default: break
            }
        }
    }

    nonisolated static func keychainKey() -> SymmetricKey? {
        guard Keychain.allowed() else { return nil }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Elio session cookies",
                                    kSecAttrAccount as String: "key"]
        var result: AnyObject?
        var lookup = query
        lookup[kSecReturnData as String] = true
        if SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess, let data = result as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        var item = query
        item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        item[kSecAttrLabel as String] = "Elio session cookies"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess ? key : nil
    }
}
