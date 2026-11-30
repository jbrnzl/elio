import SwiftUI

struct AnswerBody: View {
    @Environment(Store.self) private var store
    let model: AnswerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.state {
            case .thinking:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Le modèle local lit tes pages…")
                        .foregroundStyle(.secondary)
                }
            case .failed(let message):
                Text(message)
                    .foregroundStyle(.secondary)
            case .streaming, .done:
                Text(LocalizedStringKey(model.text.replacing(#/(?m)^\s*[-*] /#, with: "•  ")))
                    .font(.system(size: 15))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !model.sources.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sources")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(model.sources) { source in
                        Button { store.openSource(source.entry) } label: {
                            HStack(spacing: 8) {
                                Text("[\(source.number)]")
                                    .font(.system(size: 12, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Text(source.entry.title)
                                    .lineLimit(1)
                                Text("\(source.entry.url.host() ?? "") · \(store.relativeDate(source.entry.date))")
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .font(.system(size: 12.5))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help(source.entry.url.absoluteString)
                        .contextMenu {
                            Button("Ouvrir la page") { store.openSource(source.entry) }
                            if store.history.contains(where: { $0.id == source.entry.id }) {
                                Button("Voir dans l’historique") { store.openFrise(at: source.entry.id) }
                            }
                        }
                    }
                }
            }

            Text("Réponse générée sur ton Mac, sans connexion. À vérifier.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }
}

struct AnswerPanel: View {
    @Environment(Store.self) private var store
    let model: AnswerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.secondary)
                Text(model.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                Spacer()
                Button { store.closeAnswer() } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Fermer (échap)")
            }
            AnswerBody(model: model)
        }
        .padding(20)
        .frame(maxWidth: 620)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

struct OfflineView: View {
    @Environment(Store.self) private var store
    let session: FilSession
    @State private var model: AnswerModel?
    @State private var heading = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("Pas de réseau", systemImage: "wifi.slash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(heading)
                    .font(.system(size: 28, weight: .semibold))
                Text("Je recharge la page dès que la connexion revient. En attendant, voici ce que tes pages déjà vues en disent.")
                    .foregroundStyle(.secondary)
                if let model {
                    AnswerBody(model: model)
                        .padding(18)
                        .background(.background.secondary, in: .rect(cornerRadius: 16))
                }
                HStack(spacing: 10) {
                    Button("Réessayer") { session.retryOffline() }
                    Button("Ouvrir l’historique") { store.openFrise() }
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 90)
            .padding(.bottom, 100)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: session.offlineURL) { start() }
    }

    private func start() {
        guard let url = session.offlineURL else { return }
        model?.cancel()
        let intent = store.offlineIntent(url)
        heading = intent.heading
        let answer = AnswerModel(title: intent.heading)
        model = answer
        let empty = intent.isSearch ? nil : "Tu n’as encore jamais ouvert ce site dans Elio, je n’en ai donc aucune copie."
        answer.run(question: intent.question, ifEmpty: empty) { [pages = store.pages] budget in
            await pages.search(intent.question, host: intent.host, budget: budget)
        }
    }
}
