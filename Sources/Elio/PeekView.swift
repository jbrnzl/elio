import SwiftUI

struct Peek {
    let session: FilSession
    let sourceID: UUID
}

extension Store {
    func profile(of id: UUID) -> UUID? {
        fils.first { $0.id == id }?.spaceID.flatMap { spaceID in spaces.first { $0.id == spaceID }?.profileID }
    }

    func pinHome(of id: UUID) -> URL? {
        guard let fil = fils.first(where: { $0.id == id }), fil.kind == .pin else { return nil }
        return fil.homeURL ?? fil.currentURL
    }

    func openPeek(_ url: URL, from sourceID: UUID) {
        peek?.session.webView.stopLoading()
        let session = makeSession(UUID(), profile: profile(of: sourceID))
        session.load(url)
        withAnimation(.spring(duration: 0.35, bounce: 0.12)) { peek = Peek(session: session, sourceID: sourceID) }
    }

    func closePeek() {
        guard let peek else { return }
        peek.session.webView.stopLoading()
        peek.session.webView.closeAllMediaPresentations()
        withAnimation(.easeOut(duration: 0.2)) { self.peek = nil }
        if let page = sessions[peek.sourceID]?.webView { page.window?.makeFirstResponder(page) }
    }

    // The live page moves into the new fil, so nothing reloads.
    func promotePeek() {
        guard let peek else { return }
        let session = peek.session
        let url = session.webView.url ?? session.url
        let title = session.webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? url?.host() ?? "Nouveau fil"
        let source = fils.first { $0.id == peek.sourceID }
        var fil = Fil(id: session.filID, title: title, currentURL: url,
                      spaceID: source?.isFavorite == false ? source?.spaceID ?? activeSpaceID : activeSpaceID)
        if let url { fil.visits = [Visit(url: url, title: title, date: .now)] }
        let index = fils.firstIndex { $0.id == peek.sourceID }.map { $0 + 1 } ?? 0
        fils.insert(fil, at: index)
        sessions[fil.id] = session
        awake.insert(fil.id)
        lastUsed[fil.id] = .now
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            self.peek = nil
            activate(fil.id)
        }
    }
}

struct PeekView: View {
    @Environment(Store.self) private var store
    let peek: Peek

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color.black.opacity(0.18))
                    .contentShape(.rect)
                    .onTapGesture { store.closePeek() }
                VStack(spacing: 0) {
                    PeekBar(session: peek.session)
                    WebContainer(webView: peek.session.webView, cornerRadius: 9)
                        .overlay {
                            if let error = peek.session.loadError { LoadErrorView(session: peek.session, error: error) }
                        }
                        .padding([.horizontal, .bottom], 6)
                }
                .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator))
                .shadow(color: .black.opacity(0.28), radius: 24, y: 8)
                .frame(width: (proxy.size.width * 0.85).rounded(), height: (proxy.size.height * 0.85).rounded())
            }
        }
        .onAppear {
            let page = peek.session.webView
            DispatchQueue.main.async { page.window?.makeFirstResponder(page) }
        }
    }
}

private struct PeekBar: View {
    @Environment(Store.self) private var store
    let session: FilSession

    var body: some View {
        HStack(spacing: 6) {
            Button { session.webView.goBack() } label: {
                Image(systemName: "chevron.left").font(.system(size: 14))
            }
            .disabled(!session.canGoBack)
            .help("Page précédente")
            .buttonStyle(IconButtonStyle(width: 28, height: 24))
            Button { session.webView.goForward() } label: {
                Image(systemName: "chevron.right").font(.system(size: 14))
            }
            .disabled(!session.canGoForward)
            .help("Page suivante")
            .buttonStyle(IconButtonStyle(width: 28, height: 24))
            HStack(spacing: 8) {
                Text(session.webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? session.url?.host() ?? "")
                    .fontWeight(.semibold)
                if let host = session.url?.host() {
                    Text(host).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            Button { store.promotePeek() } label: {
                Label("Ouvrir dans un nouveau fil", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .help("Ouvrir dans un nouveau fil (⌘↩)")
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .glassEffect(.regular.interactive(), in: .capsule)
            Button { store.closePeek() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
            }
            .help("Fermer (Échap)")
            .buttonStyle(IconButtonStyle(width: 28, height: 24))
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 40)
        .overlay(alignment: .bottom) {
            if session.isLoading {
                GeometryReader { geo in
                    Capsule()
                        .fill(.primary.opacity(0.45))
                        .frame(width: max(12, geo.size.width * session.progress), height: 2)
                        .animation(.easeOut(duration: 0.2), value: session.progress)
                }
                .frame(height: 2)
                .padding(.horizontal, 14)
            }
        }
    }
}
