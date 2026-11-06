import Foundation
import Security

// Saved logins live in the login keychain as internet passwords, marked as Elio's so they can be listed apart.
enum PasswordVault {
    struct Login: Identifiable, Hashable {
        let server: String
        let account: String
        var id: String { server + "\n" + account }
    }

    private static let kind = "Mot de passe Elio"

    static func save(server: String, account: String, password: String) {
        guard Keychain.allowed() else { return }
        let match: [String: Any] = [kSecClass as String: kSecClassInternetPassword, kSecAttrServer as String: server,
                                    kSecAttrAccount as String: account, kSecAttrDescription as String: kind]
        let value = Data(password.utf8)
        if SecItemUpdate(match as CFDictionary, [kSecValueData as String: value] as CFDictionary) == errSecItemNotFound {
            var item = match
            item[kSecValueData as String] = value
            item[kSecAttrLabel as String] = "\(server) (Elio)"
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    static func all() -> [Login] {
        guard Keychain.allowed() else { return [] }
        let query: [String: Any] = [kSecClass as String: kSecClassInternetPassword, kSecAttrDescription as String: kind,
                                    kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let server = item[kSecAttrServer as String] as? String,
                  let account = item[kSecAttrAccount as String] as? String else { return nil }
            return Login(server: server, account: account)
        }
        .sorted { ($0.server, $0.account) < ($1.server, $1.account) }
    }

    // A login saved for example.com also serves www.example.com and accounts.example.com, and the reverse.
    static func logins(for host: String) -> [Login] {
        let host = host.lowercased()
        return all().filter { login in
            let server = login.server.lowercased()
            return server == host || host.hasSuffix("." + server) || server.hasSuffix("." + host)
                || bareHost(server) == bareHost(host)
        }
    }

    static func password(for login: Login) -> String? {
        guard Keychain.allowed() else { return nil }
        let query: [String: Any] = [kSecClass as String: kSecClassInternetPassword, kSecAttrServer as String: login.server,
                                    kSecAttrAccount as String: login.account, kSecAttrDescription as String: kind,
                                    kSecReturnData as String: true]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ login: Login) {
        guard Keychain.allowed() else { return }
        let query: [String: Any] = [kSecClass as String: kSecClassInternetPassword, kSecAttrServer as String: login.server,
                                    kSecAttrAccount as String: login.account, kSecAttrDescription as String: kind]
        SecItemDelete(query as CFDictionary)
    }

    private static func bareHost(_ host: String) -> String {
        host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
