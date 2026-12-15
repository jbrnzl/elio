import Foundation
import SwiftUI

struct SearchEngine: Identifiable, Hashable {
    let id: String
    let name: String
    let template: String

    static let defaultsKey = "searchEngine"
    static let customKey = "searchEngineCustom"
    static let customID = "custom"

    static let all: [SearchEngine] = [
        SearchEngine(id: "duckduckgo", name: "DuckDuckGo", template: "https://duckduckgo.com/?q=%s"),
        SearchEngine(id: "google", name: "Google", template: "https://www.google.com/search?q=%s"),
        SearchEngine(id: "qwant", name: "Qwant", template: "https://www.qwant.com/?q=%s"),
        SearchEngine(id: "ecosia", name: "Ecosia", template: "https://www.ecosia.org/search?q=%s"),
        SearchEngine(id: "brave", name: "Brave Search", template: "https://search.brave.com/search?q=%s"),
        SearchEngine(id: "startpage", name: "Startpage", template: "https://www.startpage.com/do/search?q=%s"),
        SearchEngine(id: "bing", name: "Bing", template: "https://www.bing.com/search?q=%s"),
        SearchEngine(id: "kagi", name: "Kagi", template: "https://kagi.com/search?q=%s"),
    ]

    static var current: SearchEngine {
        let id = UserDefaults.standard.string(forKey: defaultsKey) ?? "duckduckgo"
        if id == customID {
            let template = UserDefaults.standard.string(forKey: customKey) ?? ""
            if isValidTemplate(template) { return SearchEngine(id: customID, name: "ton moteur", template: template) }
        }
        return all.first { $0.id == id } ?? all[0]
    }

    static func select(_ id: String) {
        UserDefaults.standard.set(id, forKey: defaultsKey)
    }

    static func isValidTemplate(_ template: String) -> Bool {
        template.contains("%s") && URL(string: template.replacingOccurrences(of: "%s", with: "test"))?.host() != nil
    }

    func url(for query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        return URL(string: template.replacingOccurrences(of: "%s", with: encoded))
    }

    // "duckduckgo" for duckduckgo.com, "brave" for search.brave.com.
    private var siteLabel: String? {
        URL(string: template.replacingOccurrences(of: "%s", with: ""))?.host().flatMap(Self.siteLabel)
    }

    private static func siteLabel(_ host: String) -> String? {
        let labels = host.split(separator: ".")
        return labels.count >= 2 ? String(labels[labels.count - 2]) : nil
    }

    static func query(in url: URL) -> String? {
        guard let host = url.host(), let label = siteLabel(host),
              (all + [current]).contains(where: { $0.siteLabel == label }) else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.first { $0.name == "q" || $0.name == "query" }?.value
    }
}

struct GeneralSettings: View {
    @AppStorage(SearchEngine.defaultsKey) private var engineID = "duckduckgo"
    @AppStorage(SearchEngine.customKey) private var customTemplate = ""
    @AppStorage(PictureInPicture.autoKey) private var autoPiP = true
    @AppStorage(Store.autoArchiveKey) private var autoArchive: TimeInterval = 12 * 3600
    @AppStorage(Store.reopenKey) private var reopen = ReopenMode.fresh.rawValue
    @State private var moveAllowed = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section("Icône de l’app") {
                AppIconPicker()
                    .frame(maxWidth: .infinity)
            }
            Section {
                Picker("Moteur de recherche", selection: $engineID) {
                    ForEach(SearchEngine.all) { Text($0.name).tag($0.id) }
                    Divider()
                    Text("Personnalisé").tag(SearchEngine.customID)
                }
                if engineID == SearchEngine.customID {
                    TextField("Adresse", text: $customTemplate, prompt: Text("https://exemple.com/search?q=%s"))
                    if !customTemplate.isEmpty && !SearchEngine.isValidTemplate(customTemplate) {
                        Text("L’adresse doit être complète et contenir %s à la place de la recherche.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else {
                        Text("Mets %s à l’endroit où va ta recherche. Tant que l’adresse n’est pas valide, Elio utilise DuckDuckGo.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Picker("Fermer les onglets inutilisés après", selection: $autoArchive) {
                    ForEach(Store.autoArchiveChoices, id: \.1) { Text($0.0).tag($0.1) }
                }
                Picker("À la réouverture", selection: $reopen) {
                    Text("Repartir de zéro").tag(ReopenMode.fresh.rawValue)
                    Text("Retrouver mes onglets").tag(ReopenMode.restore.rawValue)
                }
                Text("Les épingles et les favoris restent toujours. Un onglet fermé se retrouve dans l’historique et la recherche, et Elio propose de rouvrir ceux de ta dernière session.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if PictureInPicture.isSupported {
                Section {
                    Toggle("Image dans l’image automatique", isOn: $autoPiP)
                    Text("Une vidéo qui joue continue dans une petite fenêtre quand tu changes d’onglet ou d’app, et revient dans la page à ton retour.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if moveAllowed {
                        Text("Balaie deux doigts sur la vidéo flottante pour l’envoyer dans un coin.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        LabeledContent {
                            Button("Autoriser…") { PiPMover.askForPermission() }
                        } label: {
                            Text("Déplacer la vidéo flottante à deux doigts")
                            Text("Il faut pour cela l’accès Accessibilité dans les Réglages Système.")
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in moveAllowed = AXIsProcessTrusted() }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 460, height: (engineID == SearchEngine.customID ? 316 : 212) + 122 + (PictureInPicture.isSupported ? (moveAllowed ? 124 : 164) : 0))
    }
}
