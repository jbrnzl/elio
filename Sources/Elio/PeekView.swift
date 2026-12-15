import SwiftUI

private struct PromotingPeek: TransactionKey {
    static let defaultValue = false
}

extension Transaction {
    var promotingPeek: Bool {
        get { self[PromotingPeek.self] }
        set { self[PromotingPeek.self] = newValue }
    }
}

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

    // Back and forward follow the page in front: the preview while it is open.
    var navigatedSession: FilSession? { peek?.session ?? activeSession }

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
        closeFind()
        if let page = sessions[peek.sourceID]?.webView { page.window?.makeFirstResponder(page) }
    }

    // The live page moves into the new fil, so nothing reloads.
    func promotePeek() {
        guard let peek else { return }
        let session = peek.session
        let url = session.webView.url ?? session.url
        let title = session.webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? url?.host() ?? "Nouvel onglet"
        let source = fils.first { $0.id == peek.sourceID }
        var fil = Fil(id: session.filID, title: title, currentURL: url,
                      spaceID: source?.inEverySpace == false ? source?.spaceID ?? activeSpaceID : activeSpaceID)
        if let url { fil.visits = [Visit(url: url, title: title, date: .now)] }
        let index = fils.firstIndex { $0.id == peek.sourceID }.map { $0 + 1 } ?? 0
        sessions[fil.id] = session
        awake.insert(fil.id)
        lastUsed[fil.id] = .now
        // The sidebar glides to the new fil; the page itself swaps at once.
        var transaction = Transaction(animation: .spring(duration: 0.38, bounce: 0.16))
        transaction.disablesAnimations = true
        transaction.promotingPeek = true
        withTransaction(transaction) {
            fils.insert(fil, at: index)
            self.peek = nil
            activate(fil.id)
        }
    }
}

struct PeekView: View {
    @Environment(Store.self) private var store
    let peek: Peek

    private static let radius: CGFloat = 18
    private static let strip: CGFloat = 24
    private static let buttons: CGFloat = 36
    private static let gap: CGFloat = 17

    var body: some View {
        let session = peek.session
        GeometryReader { proxy in
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color.black.opacity(0.32))
                    .contentShape(.rect)
                    .onTapGesture { store.closePeek() }
                HStack(alignment: .top, spacing: Self.gap) {
                    WebContainer(webView: session.webView, cornerRadius: Self.radius, topInset: Self.strip)
                        .overlay {
                            if let error = session.loadError { LoadErrorView(session: session, error: error) }
                        }
                        .overlay(alignment: .top) { strip(session) }
                        .overlay(alignment: .topTrailing) {
                            if store.findVisible {
                                StaysPut { FindBar().environment(store) }
                                    .padding(.top, Self.strip + 10)
                                    .padding(.trailing, 12)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }
                        }
                        .background(Color(nsColor: session.pageColor), in: .rect(cornerRadius: Self.radius, style: .continuous))
                        .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
                        .frame(width: (proxy.size.width * 0.8).rounded())
                    StaysPut {
                        VStack(spacing: 10) {
                            PeekButton(icon: "xmark", help: "Fermer (Échap)") { store.closePeek() }
                            PeekButton(icon: "arrow.up.left.and.arrow.down.right", help: "Ouvrir dans un nouvel onglet (⌘↩)") { store.promotePeek() }
                        }
                        .environment(\.colorScheme, .dark)
                    }
                    .frame(width: Self.buttons)
                    .padding(.top, 14)
                }
                // The page stays centered: the buttons hang off its side.
                .offset(x: (Self.buttons + Self.gap) / 2)
                .padding(.vertical, 8)
            }
        }
        .onAppear {
            let page = session.webView
            DispatchQueue.main.async { page.window?.makeFirstResponder(page) }
        }
    }

    private func strip(_ session: FilSession) -> some View {
        Text(session.url?.shortHost ?? "")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: Self.strip)
            .background {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color(nsColor: session.pageColor).opacity(0.7)
                }
            }
            .overlay(alignment: .bottom) {
                if session.isLoading {
                    GeometryReader { geo in
                        Capsule()
                            .fill(.primary.opacity(0.45))
                            .frame(width: max(12, geo.size.width * session.progress), height: 2)
                            .animation(.easeOut(duration: 0.2), value: session.progress)
                    }
                    .frame(height: 2)
                }
            }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: Self.radius, topTrailingRadius: Self.radius, style: .continuous))
            .environment(\.colorScheme, session.pageColor.isDark ? .dark : .light)
            .allowsHitTesting(false)
    }
}

private struct PeekButton: View {
    let icon: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 36, height: 36)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(help)
    }
}
