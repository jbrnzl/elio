import SwiftUI
import WebKit

struct ExtensionsManager: View {
    let extensions: WebExtensions

    var body: some View {
        VStack(spacing: 0) {
            if extensions.contexts.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("Aucune extension. Elio bloque déjà les pubs sans extension ; pour le reste, ouvre une extension du Chrome Web Store et clique sur « Ajouter à Elio ».")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    Button("Trouver des extensions…") { find() }
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(extensions.contexts, id: \.uniqueIdentifier) { context in
                    ExtensionRow(extensions: extensions, context: context)
                }
                .listStyle(.inset)
                Divider()
                HStack {
                    Text("Sur la page d’une extension du Chrome Web Store, clique sur « Ajouter à Elio ».")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Trouver des extensions…") { find() }
                }
                .padding(12)
            }
        }
        .font(.system(size: 13))
        .frame(minWidth: 480, minHeight: 320)
    }

    private func find() {
        _ = extensions.store?.openFil(WebExtensions.store, inBackground: false)
        extensions.store?.activeSession?.webView.window?.makeKeyAndOrderFront(nil)
    }
}

private struct ExtensionRow: View {
    let extensions: WebExtensions
    let context: WKWebExtensionContext
    @State private var showsAccess = false

    var body: some View {
        let _ = extensions.revision
        let webExtension = context.webExtension
        let on = extensions.isEnabled(context)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                if let icon = webExtension.icon(for: CGSize(width: 32, height: 32)) {
                    Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                } else {
                    Image(systemName: "puzzlepiece.extension").font(.system(size: 24)).frame(width: 32, height: 32)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(webExtension.displayName ?? context.uniqueIdentifier).fontWeight(.semibold)
                        if let version = webExtension.displayVersion ?? webExtension.version {
                            Text(version).foregroundStyle(.secondary)
                        }
                    }
                    if let text = webExtension.displayDescription, !text.isEmpty {
                        Text(text).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Text(on ? extensions.accessSummary(context) : "Désactivée")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Activée", isOn: Binding(get: { on }, set: { extensions.setEnabled(context, $0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help(on ? "Désactiver" : "Activer")
            }
            HStack(spacing: 8) {
                Button(showsAccess ? "Masquer les autorisations" : "Autorisations") { showsAccess.toggle() }
                if context.optionsPageURL != nil {
                    Button("Options") { extensions.openOptions(context) }
                        .disabled(!on)
                }
                Spacer()
                Button("Retirer…", role: .destructive) { extensions.uninstall(context) }
            }
            .controlSize(.small)
            .padding(.leading, 44)
            if showsAccess {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(extensions.accessItems(context)) { item in
                        HStack(spacing: 4) {
                            Text(item.label)
                            if !item.required {
                                Text("facultatif").font(.system(size: 11)).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            if item.editable {
                                Toggle(item.label, isOn: Binding(get: { item.granted }, set: { item.set($0) }))
                                    .toggleStyle(.switch)
                                    .controlSize(.mini)
                                    .labelsHidden()
                            } else {
                                Text("Nécessaire").font(.system(size: 11)).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    if extensions.accessItems(context).isEmpty {
                        Text("Elle ne demande aucun accès particulier.").foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 44)
            }
        }
        .padding(.vertical, 6)
        .opacity(on ? 1 : 0.6)
    }
}
