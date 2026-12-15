import AppKit
import Security
import SecurityInterface
import SwiftUI
import WebKit

enum SiteSecurity: Equatable {
    case none
    case secure
    case insecure(Reason)

    enum Reason: Equatable {
        case http, mixed, certificate
    }

    // Mixed content waits for the load to end: until the new page commits, the flag still belongs to the previous one.
    static func of(url: URL?, onlySecure: Bool, trusted: Bool, loading: Bool) -> SiteSecurity {
        guard let url, url.host() != nil else { return .none }
        switch url.scheme?.lowercased() {
        case "http": return .insecure(.http)
        case "https":
            if !trusted { return .insecure(.certificate) }
            return onlySecure || loading ? .secure : .insecure(.mixed)
        default: return .none
        }
    }

    var flagged: Bool {
        if case .insecure = self { true } else { false }
    }

    var title: String {
        flagged ? "Connexion non sécurisée" : "Connexion sécurisée"
    }

    var explanation: String {
        switch self {
        case .none: ""
        case .secure: "Ce que tu envoies et reçois est chiffré."
        case .insecure(.http): "Ce site n’utilise pas HTTPS : ce que tu y tapes peut être lu en chemin."
        case .insecure(.mixed): "La page est chiffrée, mais certains de ses éléments arrivent sans HTTPS."
        case .insecure(.certificate): "Le certificat du site n’est pas reconnu comme valide."
        }
    }
}

struct CertificateSummary: Equatable {
    var subject: String?
    var issuer: String?
    var expires: Date?

    init(trust: SecTrust) {
        let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] ?? []
        subject = chain.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        issuer = chain.dropFirst().first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        expires = chain.first.flatMap { SecCertificateCopyNotValidAfterDate($0) as Date? }
    }
}

// Cookies, storage and cache, as WebKit groups them per registrable domain.
@MainActor
enum SiteData {
    static let cacheTypes: Set = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache,
                                  WKWebsiteDataTypeOfflineWebApplicationCache]

    static func matches(_ recordName: String, site: String) -> Bool {
        let name = recordName.lowercased()
        return name == site || name.hasSuffix("." + site)
    }

    @discardableResult
    static func clear(site: String, in store: WKWebsiteDataStore) async -> Int {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types).filter { matches($0.displayName, site: site) }
        guard !records.isEmpty else { return 0 }
        await store.removeData(ofTypes: types, for: records)
        return records.count
    }

    static func clear(_ types: Set<String>, in stores: [WKWebsiteDataStore]) async {
        for store in stores {
            await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        }
    }

    // Every space's profile, including those of spaces since deleted.
    static func profileStores(_ profiles: [UUID]) async -> [WKWebsiteDataStore] {
        let ids = Set(profiles).union(await WKWebsiteDataStore.allDataStoreIdentifiers)
        return [.default()] + ids.map { WKWebsiteDataStore(forIdentifier: $0) }
    }
}

extension Store {
    func clearSiteData() {
        guard let session = activeSession, let url = session.url, let site = LinkPolicy.site(of: url) else { return }
        let dataStore = session.webView.configuration.websiteDataStore
        Task {
            let removed = await SiteData.clear(site: site, in: dataStore)
            session.webView.reload()
            showToast(removed == 0 ? "Rien à effacer pour \(site)." : "Cookies et données de \(site) effacés.")
        }
    }

    func clearCache() {
        Task {
            await SiteData.clear(SiteData.cacheTypes, in: await SiteData.profileStores(spaces.compactMap(\.profileID)))
            showToast("Cache effacé dans tous les espaces.")
        }
    }

    func clearBrowsingData() {
        Task {
            await SiteData.clear(WKWebsiteDataStore.allWebsiteDataTypes(), in: await SiteData.profileStores(spaces.compactMap(\.profileID)))
            showToast("Cookies et données de navigation effacés.")
        }
    }

    func clearDataRows(_ words: [String]) -> [CoucheRow] {
        guard Self.isCommand(words, ["cache", "cookie", "cookies", "effacer", "vider", "nettoyer", "donnees", "supprimer"]) else { return [] }
        var rows: [CoucheRow] = []
        if let site = activeSession?.url.flatMap(LinkPolicy.site) {
            rows.append(CoucheRow(id: "clear-site", icon: "trash", title: "Effacer les cookies et données de \(site)",
                                  detail: "Dans cet espace · recharge la page", badge: "Données", action: .clearSiteData))
        }
        rows.append(CoucheRow(id: "clear-cache", icon: "arrow.trianglehead.2.clockwise", title: "Effacer le cache",
                              detail: "Tous les espaces · tes connexions restent", badge: "Données", action: .clearCache))
        rows.append(CoucheRow(id: "clear-data", icon: "xmark.bin", title: "Effacer les cookies et données de navigation…",
                              detail: "Tous les espaces · te déconnecte des sites", badge: "Données", action: .clearBrowsingData))
        return rows
    }
}

struct ClearDataConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    let clear: () -> Void

    func body(content: Content) -> some View {
        content.alert("Effacer les cookies et données de navigation ?", isPresented: $isPresented) {
            Button("Effacer", role: .destructive, action: clear)
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les cookies, le stockage des sites et le cache de tous les espaces seront supprimés : tu seras déconnecté des sites. Tes onglets, ton historique et tes mots de passe restent.")
        }
    }
}

struct PrivacySettings: View {
    @Environment(Store.self) private var store
    @State private var confirming = false

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("Effacer le cache") { store.clearCache() }
                } label: {
                    Text("Cache")
                    Text("Les copies des pages et images gardées pour aller plus vite. Tes connexions restent.")
                }
                LabeledContent {
                    Button("Effacer…") { confirming = true }
                } label: {
                    Text("Cookies et données de navigation")
                    Text("Cookies, stockage des sites et cache de tous les espaces. Tu seras déconnecté des sites.")
                }
            } footer: {
                Text("Pour un seul site, clique sur le cadenas dans la barre d’adresse.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 260)
        .modifier(ClearDataConfirmation(isPresented: $confirming) { store.clearBrowsingData() })
    }
}

// A padlock that comes up with the other buttons on hover; a page that is not secure says so all the time.
struct SecurityButton: View {
    @Environment(Store.self) private var store
    let hover: Bool
    @State private var shown = false

    var body: some View {
        let session = store.activeSession
        let security = session?.security ?? .none
        if security != .none && (hover || shown || security.flagged) {
            Button { shown.toggle() } label: {
                if security.flagged {
                    Label("Non sécurisé", systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                } else {
                    Image(systemName: "lock.fill").font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(IconButtonStyle(width: security.flagged ? nil : 30, height: 28))
            .help(security.title)
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                if let session { SecurityPopover(session: session) { shown = false }.environment(store) }
            }
            .transition(.opacity)
        }
    }
}

struct SecurityPopover: View {
    @Environment(Store.self) private var store
    let session: FilSession
    let dismiss: () -> Void

    var body: some View {
        let security = session.security
        let certificate = session.serverTrust.map(CertificateSummary.init)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                FaviconView(url: session.url, title: session.url?.shortHost ?? "", size: 16)
                Text(session.url?.host() ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: security.flagged ? "exclamationmark.triangle.fill" : "lock.fill")
                    .foregroundStyle(security.flagged ? .orange : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(security.title).font(.system(size: 12.5, weight: .medium))
                    Text(security.explanation).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let certificate, certificate.issuer != nil || certificate.expires != nil {
                VStack(alignment: .leading, spacing: 2) {
                    if let issuer = certificate.issuer { Text("Certificat délivré par \(issuer)") }
                    if let expires = certificate.expires { Text("Valide jusqu’au \(expires.formatted(date: .long, time: .omitted))") }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
            if let trust = session.serverTrust {
                Button("Afficher le certificat") {
                    dismiss()
                    SFCertificatePanel.shared()?.runModal(for: trust, showGroup: true)
                }
                .controlSize(.small)
            }
            Divider()
            Button("Effacer les cookies et données de ce site", role: .destructive) {
                dismiss()
                store.clearSiteData()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red)
            .font(.system(size: 12.5))
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }
}
