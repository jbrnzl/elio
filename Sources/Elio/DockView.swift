import SwiftUI

struct ToastView: View {
    @Environment(Store.self) private var store
    let toast: Toast

    var body: some View {
        HStack(spacing: 12) {
            Text(toast.text)
                .lineLimit(1)
            if let title = toast.actionTitle, let action = toast.action {
                Button(title) {
                    action()
                    store.toast = nil
                }
                .buttonStyle(.plain)
                .fontWeight(.semibold)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
    }
}

struct DockView: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 6) {
            if store.showFils {
                Button { store.toggleCouche(.newFil) } label: {
                    Label("Nouveau fil", systemImage: "plus")
                }
                Text("\(Store.count(store.threads.count, "fil")) · pince ou échap pour revenir")
                    .foregroundStyle(.secondary)
            } else if let session = store.activeSession {
                Button { session.webView.goBack() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15))
                }
                .disabled(!session.canGoBack)
                .help("Page précédente")
                .buttonStyle(IconButtonStyle(width: 30, height: 26))
                Button { session.webView.goForward() } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15))
                }
                .disabled(!session.canGoForward)
                .help("Page suivante")
                .buttonStyle(IconButtonStyle(width: 30, height: 26))
                Button { store.toggleCouche() } label: {
                    HStack(spacing: 8) {
                        Text(store.activeFil?.title ?? "")
                            .fontWeight(.semibold)
                        if let host = session.url?.host() {
                            Text(host)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                }
                Button { store.copyURL() } label: {
                    Image(systemName: "link")
                        .font(.system(size: 15))
                }
                .help("Copier le lien de la page (⇧⌘C)")
                .buttonStyle(IconButtonStyle(width: 30, height: 26))
                Button { store.openFils() } label: {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 15))
                }
                .help("Vue des fils")
                .buttonStyle(IconButtonStyle(width: 30, height: 26))
                Button { store.openFrise() } label: {
                    Image(systemName: "clock")
                        .font(.system(size: 15))
                }
                .help("Frise du temps")
                .buttonStyle(IconButtonStyle(width: 30, height: 26))
                ForEach(store.extensions.contexts, id: \.uniqueIdentifier) { context in
                    ExtensionButton(extensions: store.extensions, context: context)
                }
            } else {
                Button { store.toggleCouche(.newFil) } label: {
                    Label("Nouveau fil", systemImage: "plus")
                }
            }
        }
        .font(.system(size: 13))
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .overlay(alignment: .bottomLeading) {
            if let session = store.activeSession, session.isLoading, !store.showFils {
                GeometryReader { geo in
                    Capsule()
                        .fill(.primary.opacity(0.45))
                        .frame(width: max(12, geo.size.width * session.progress), height: 2)
                        .animation(.easeOut(duration: 0.2), value: session.progress)
                }
                .frame(height: 2)
                .padding(.horizontal, 14)
                .padding(.bottom, 2)
            }
        }
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}
