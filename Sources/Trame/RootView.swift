import SwiftUI

struct RootView: View {
    @Environment(Store.self) private var store
    @Namespace private var ns
    @State private var monitor = EventMonitor()

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)

            if let session = store.activeSession {
                WebContainer(webView: session.webView)
                    .id(session.filID)
                    .opacity(store.showFils || store.showFrise ? 0 : 1)
                    .allowsHitTesting(!store.showFils && !store.showFrise)
            } else if !store.showFils && !store.showFrise {
                EmptyStart()
            }

            if let session = store.activeSession, session.offlineURL != nil, !store.showFils, !store.showFrise {
                OfflineView(session: session)
                    .transition(.opacity)
            }

            if store.flipping, let id = store.activeID, let image = store.snapshots[id] {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .matchedGeometryEffect(id: id, in: ns)
                    .allowsHitTesting(false)
            }

            if store.showFils {
                FilsGridView(ns: ns)
                    .transition(.opacity)
            }

            if store.showFrise {
                FriseView()
                    .transition(.opacity)
            } else {
                VStack {
                    Spacer()
                    DockView()
                        .padding(.bottom, 14)
                }
            }

            if let answer = store.answer, !store.coucheVisible, !store.showFrise {
                VStack {
                    AnswerPanel(model: answer)
                        .padding(.top, 84)
                    Spacer()
                }
                .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }

            if store.coucheVisible {
                Color.black.opacity(0.22)
                    .onTapGesture { store.closeCouche() }
                    .transition(.opacity)
                VStack {
                    CoucheView()
                        .padding(.top, 84)
                    Spacer()
                }
                .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            WindowDragArea()
                .frame(height: 28)
                .ignoresSafeArea()
        }
        .onAppear { monitor.install(store) }
    }
}

struct EmptyStart: View {
    var body: some View {
        VStack(spacing: 10) {
            Text("Trame")
                .font(.system(size: 44, weight: .semibold, design: .serif))
            Text("⌘K pour ouvrir la couche, ⌘N pour commencer un fil")
                .foregroundStyle(.secondary)
        }
    }
}
