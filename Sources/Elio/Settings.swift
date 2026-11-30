import AppKit
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("Général", systemImage: "gearshape") }
            PasswordSettings()
                .tabItem { Label("Mots de passe", systemImage: "key") }
            ContentBlockerSettings()
                .tabItem { Label("Blocage", systemImage: "shield") }
            NotificationSettings()
                .tabItem { Label("Notifications", systemImage: "bell") }
            PrivacySettings()
                .tabItem { Label("Confidentialité", systemImage: "hand.raised") }
        }
    }
}

struct PasswordSettings: View {
    @State private var logins = PasswordVault.all()
    @State private var query = ""
    @State private var copied: PasswordVault.Login?

    private var shown: [PasswordVault.Login] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? logins : logins.filter { $0.server.lowercased().contains(q) || $0.account.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Rechercher", text: $query)
                    .textFieldStyle(.roundedBorder)
                Text(logins.count == 1 ? "1 mot de passe" : "\(logins.count) mots de passe")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            if logins.isEmpty {
                Text("Aucun mot de passe enregistré. Elio propose d’enregistrer ceux que tu tapes, et Fichier › Importer depuis reprend ceux d’Arc, Chrome ou Dia.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 8)
            } else {
                List(shown) { login in
                    HStack(spacing: 10) {
                        FaviconView(url: URL(string: "https://\(login.server)"), title: login.server, size: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(login.server).lineLimit(1)
                            Text(login.account.isEmpty ? "Sans identifiant" : login.account)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button(copied == login ? "Copié" : "Copier") { copy(login) }
                            .buttonStyle(.borderless)
                        Button(role: .destructive) { delete(login) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("Supprimer")
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
        .padding(16)
        .frame(width: 520, height: 420)
        .onAppear { logins = PasswordVault.all() }
    }

    private func copy(_ login: PasswordVault.Login) {
        guard let password = PasswordVault.password(for: login) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(password, forType: .string)
        copied = login
    }

    private func delete(_ login: PasswordVault.Login) {
        PasswordVault.delete(login)
        logins = PasswordVault.all()
    }
}
