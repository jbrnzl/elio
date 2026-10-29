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
                    .opacity(store.showFils || store.showFrise || store.flipping ? 0 : 1)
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
                VStack(spacing: 10) {
                    Spacer()
                    if let toast = store.toast {
                        ToastView(toast: toast)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    ZStack(alignment: .bottom) {
                        Capsule()
                            .fill(.secondary.opacity(0.35))
                            .frame(width: 40, height: 5)
                            .padding(.bottom, 6)
                            .opacity(store.dockShown ? 0 : 1)
                        DockView()
                            .padding(.bottom, 14)
                            .offset(y: store.dockShown ? 0 : 70)
                            .opacity(store.dockShown ? 1 : 0)
                    }
                }
                .animation(.spring(duration: 0.4, bounce: 0.2), value: store.dockShown)
            }

            if let answer = store.answer, !store.coucheVisible, !store.showFrise {
                VStack {
                    AnswerPanel(model: answer)
                        .padding(.top, 84)
                    Spacer()
                }
                .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }

            if let step = store.onboardingStep, step != .welcome, step != .done {
                OnboardingCard(step: step)
                    .padding(store.showFrise ? .top : .bottom, store.showFrise ? 40 : 78)
                    .padding(.trailing, store.showFrise ? 40 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: store.showFrise ? .topTrailing : .bottom)
                    .zIndex(5)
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

            if store.onboardingStep == .welcome {
                WelcomeView()
                    .transition(.opacity)
                    .zIndex(10)
            }
            if store.onboardingStep == .done {
                OnboardingDoneView()
                    .transition(.opacity.combined(with: .scale(scale: 1.03)))
                    .zIndex(10)
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .topLeading) {
            WindowDragArea()
                .frame(width: 140, height: 30)
                .ignoresSafeArea()
        }
        .onAppear {
            monitor.install(store)
            NSApp.windows.forEach { $0.acceptsMouseMovedEvents = true }
        }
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
