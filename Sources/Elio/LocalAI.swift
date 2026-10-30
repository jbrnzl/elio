import Foundation
import FoundationModels

struct Source: Identifiable {
    var number: Int
    let entry: HistoryEntry
    let excerpt: String
    var id: Int { number }
}

enum LocalAI {
    static let instructions = """
    Tu es l’assistant local du navigateur Elio. Tu tournes sur le Mac de l’utilisateur, sans connexion.
    Réponds en français, en 2 à 5 phrases courtes, ou en 3 points courts si on te demande un résumé.
    Appuie-toi d’abord sur les extraits de pages fournis et cite-les avec leur numéro, par exemple [1].
    Si les extraits ne répondent pas à la question, dis-le en une phrase, puis donne ce que tu sais \
    en commençant par « Hors de tes pages : ».
    N’invente jamais de prix, d’horaires, de chiffres ni d’actualité.
    """

    // Shown on any Mac that can run the model, even before it is ready, so people learn why it does not answer yet.
    static var canOffer: Bool {
        if case .unavailable(.deviceNotEligible) = SystemLanguageModel.default.availability { return false }
        return true
    }

    static var shortStatus: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.appleIntelligenceNotEnabled): "Active d’abord Apple Intelligence dans Réglages Système"
        case .unavailable(.modelNotReady): "Le modèle d’Apple se télécharge encore"
        case .unavailable: "Le modèle d’Apple n’est pas disponible"
        }
    }

    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return "Ce Mac ne peut pas faire tourner le modèle local d’Apple."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Pour que je puisse répondre, active Apple Intelligence dans Réglages Système › Apple Intelligence et Siri."
        case .unavailable(.modelNotReady):
            return "Le modèle local se télécharge encore. Réessaie dans quelques minutes."
        case .unavailable:
            return "Le modèle local n’est pas disponible."
        }
    }

    static func prompt(question: String, sources: [Source]) -> String {
        var text = "Question : \(question)\n\n"
        if sources.isEmpty {
            text += "Aucun extrait de page n’est disponible.\n"
        } else {
            text += "Extraits de pages déjà visitées :\n\n"
            for source in sources {
                let date = source.entry.date.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "fr_FR")))
                text += "[\(source.number)] \(source.entry.title) (\(source.entry.url.host() ?? ""), \(date))\n\(source.excerpt)\n\n"
            }
        }
        return text
    }
}

@MainActor
@Observable
final class AnswerModel {
    enum State: Equatable {
        case thinking, streaming, done
        case failed(String)
    }

    let title: String
    var text = ""
    var sources: [Source] = []
    var state = State.thinking
    @ObservationIgnored private var task: Task<Void, Never>?

    init(title: String) {
        self.title = title
    }

    func run(question: String, sources: [Source]) {
        self.sources = sources
        if let reason = LocalAI.unavailableReason {
            state = .failed(reason)
            return
        }
        let prompt = LocalAI.prompt(question: question, sources: sources)
        task = Task { await generate(prompt) }
    }

    func fail(_ message: String) {
        state = .failed(message)
    }

    func cancel() {
        task?.cancel()
    }

    private func generate(_ prompt: String) async {
        let session = LanguageModelSession(instructions: LocalAI.instructions)
        do {
            for try await partial in session.streamResponse(to: prompt) {
                text = partial.content
                state = .streaming
            }
            state = .done
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize:
                state = .failed("Trop de texte pour le modèle local.")
            case .guardrailViolation:
                state = .failed("Le modèle local a refusé de répondre sur ce sujet.")
            default:
                state = .failed(error.localizedDescription)
            }
        } catch is CancellationError {
            return
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
