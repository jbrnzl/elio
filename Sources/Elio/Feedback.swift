import SwiftUI

enum FeedbackKind: String, Identifiable, CaseIterable {
    case bug, idea

    var id: String { rawValue }
    var title: String { self == .bug ? "Signaler un bug" : "Proposer une idée" }
    var label: String { self == .bug ? "Bug" : "Idée" }
    var prompt: String {
        self == .bug ? "Qu’est-ce qui s’est passé ? Qu’est-ce que tu attendais ?" : "Qu’est-ce qui rendrait Elio meilleur pour toi ?"
    }
}

struct FeedbackContext {
    let prompt: String
    let diagnostic: String
}

enum Feedback {
    // The publishable key only lets the app add a row: nobody can read the table with it.
    private static let endpoint = URL(string: "https://sodmkymwoxsvlgbbxmei.supabase.co/rest/v1/feedback")!
    private static let key = "sb_publishable_nx-VUFC5qaWujL5SrwfFzg_vZg7wsTb"

    struct Failure: Error {}

    static func send(kind: FeedbackKind, message: String, contact: String, page: URL?, diagnostic: String?) async throws {
        var body: [String: String] = [
            "kind": kind.rawValue,
            "message": message,
            "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            "os_version": ProcessInfo.processInfo.operatingSystemVersionString,
        ]
        if !contact.isEmpty { body["contact"] = contact }
        if let page { body["page"] = page.absoluteString }
        if let diagnostic { body["diagnostic"] = diagnostic }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONEncoder().encode(body)
        let (_, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 201 else { throw Failure() }
    }
}

struct FeedbackView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var kind: FeedbackKind
    let context: FeedbackContext?
    @State private var includeDiagnostic = true
    @State private var showDiagnostic = false
    @State private var message = ""
    @AppStorage("feedbackContact") private var contact = ""
    @State private var includePage = false
    @State private var sending = false
    @State private var failed = false
    @FocusState private var focused: Bool

    var body: some View {
        let page = store.activeSession?.url
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(kind.title)
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Picker("", selection: $kind) {
                    ForEach(FeedbackKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            TextEditor(text: $message)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 150)
                .background(.primary.opacity(0.05), in: .rect(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if message.isEmpty {
                        Text(context?.prompt ?? kind.prompt)
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }
                .focused($focused)
            TextField("Ton prénom ou ton e-mail, si tu veux une réponse (facultatif)", text: $contact)
                .textFieldStyle(.roundedBorder)
            if let host = page?.host() {
                Toggle("Joindre l’adresse de la page (\(host))", isOn: $includePage)
                    .toggleStyle(.checkbox)
            }
            if let diagnostic = context?.diagnostic {
                HStack(spacing: 6) {
                    Toggle("Joindre le rapport technique", isOn: $includeDiagnostic)
                        .toggleStyle(.checkbox)
                    Button("Voir") { showDiagnostic.toggle() }
                        .buttonStyle(.link)
                        .popover(isPresented: $showDiagnostic) {
                            ScrollView {
                                Text(diagnostic)
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                            }
                            .frame(width: 460, height: 280)
                        }
                }
            }
            Text("Elio joint aussi sa version et celle de macOS, rien d’autre.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack {
                if failed {
                    Text("Envoi impossible. Vérifie ta connexion et réessaie.")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                }
                Spacer()
                Button("Annuler") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(sending ? "Envoi…" : "Envoyer") {
                    sending = true
                    failed = false
                    Task {
                        do {
                            try await Feedback.send(kind: kind, message: text, contact: contact.trimmingCharacters(in: .whitespaces),
                                                    page: includePage ? page : nil,
                                                    diagnostic: includeDiagnostic ? context?.diagnostic : nil)
                            dismiss()
                            store.showToast("Merci ! Ton retour est bien arrivé.")
                        } catch {
                            failed = true
                        }
                        sending = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.isEmpty || sending)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { focused = true }
    }
}
