import SwiftUI

struct RootView: View {
    @Environment(Store.self) private var store
    @Namespace private var ns
    @State private var monitor = EventMonitor()

    // Pinned sidebar: the window turns into sidebar material and the page sits on it as a rounded card.
    private var docked: Bool { store.sidebarPinned && !store.showFils && !store.showFrise }

    // The window's own buttons and drag corner only show with the sidebar or when the pointer asks for them.
    private var windowChromeVisible: Bool {
        store.sidebarVisible || store.pointerNearWindowControls || store.showFils || store.showFrise
            || store.onboardingStep == .welcome || store.onboardingStep == .done
    }

    // Floating panels center on the page, not on the window, while the sidebar is pinned beside it.
    private var pageInset: CGFloat { store.sidebarPinned && store.sidebarVisible && !store.showFrise ? store.sidebarWidth : 0 }

    var body: some View {
        ZStack {
            SidebarMaterial()
            // The active space's color tints the frame around the page, like Arc.
            (store.activeSpace?.color?.color ?? .clear)
                .opacity(0.16)
                .animation(.easeInOut(duration: 0.3), value: store.activeSpaceID)
            Color(nsColor: .windowBackgroundColor)
                .opacity(docked ? 0 : 1)

            Group {
                if let session = store.activeSession {
                    WebContainer(webView: session.webView, cornerRadius: docked ? 10 : 0)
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
            }
            // The web view rounds its own layer: a SwiftUI clip mask keeps its old size when the page grows back.
            .background {
                RoundedRectangle(cornerRadius: docked ? 10 : 0, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(docked ? 0.16 : 0), radius: 5, y: 1)
            }
            .padding(docked ? EdgeInsets(top: 8, leading: store.sidebarWidth, bottom: 8, trailing: 8) : EdgeInsets())
            .animation(.spring(duration: 0.3, bounce: 0.1), value: docked)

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
                    .padding(.leading, store.sidebarPinned && store.onboardingStep != .welcome ? store.sidebarWidth : 0)
                    .transition(.opacity)
            }

            if store.showFils || store.showFrise {
                ViewSwitcher()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(3)
            }

            if store.showFrise {
                FriseView()
                    .transition(.opacity)
            } else {
                VStack(spacing: 10) {
                    Spacer()
                    if let url = store.activeSession?.url, url.host() == "chromewebstore.google.com", url.path().contains("/detail/"),
                       !store.coucheVisible, store.toast == nil {
                        ChromeStorePill(extensions: store.extensions, url: url)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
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
                .padding(.leading, pageInset)
                .padding(.horizontal, 12)
                .animation(.spring(duration: 0.4, bounce: 0.2), value: store.dockShown)
            }

            let logins = LoginAssistant.shared
            if logins.offer != nil || logins.saveOffer != nil, !store.showFils, !store.showFrise, !store.coucheVisible {
                LoginOfferPill(assistant: logins)
                    .padding(.top, docked ? 22 : 14)
                    .padding(.leading, pageInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(3)
            }

            if let ready = UpdateState.shared.ready, store.onboardingStep == nil, !store.showFrise {
                UpdatePill(ready: ready)
                    .padding(.bottom, 16)
                    .padding(.trailing, docked ? 22 : 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(3)
            }

            if store.findVisible && !store.showFils && !store.showFrise {
                FindBar()
                    .padding(.top, 14)
                    .padding(.trailing, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if store.sidebarVisible && !store.showFrise && store.onboardingStep != .welcome {
                SidebarView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(4)
            }

            if let answer = store.answer, !store.coucheVisible, !store.showFrise {
                VStack {
                    AnswerPanel(model: answer)
                        .padding(.top, 84)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.leading, pageInset)
                .zIndex(6)
                .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }

            if let step = store.onboardingStep, step != .welcome, step != .done {
                OnboardingCard(step: step)
                    .animation(.snappy, value: store.coucheVisible)
                    .padding(.leading, store.showFrise ? 0 : pageInset)
                    .padding(store.showFrise ? .top : .bottom, store.showFrise ? 40 : 78)
                    .padding(.trailing, store.showFrise ? 40 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: store.showFrise ? .topTrailing : .bottom)
                    .zIndex(8)
            }

            if store.coucheVisible {
                Color.black.opacity(0.22)
                    .onTapGesture { store.closeCouche() }
                    .transition(.opacity)
                    .zIndex(6)
                VStack {
                    CoucheView()
                        .padding(.top, 84)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.leading, pageInset)
                .zIndex(7)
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
        .animation(.spring(duration: 0.3, bounce: 0.12), value: store.sidebarVisible)
        .overlay(alignment: .topLeading) {
            // The sidebar has its own drag strip; over a bare page, only the buttons' corner moves the window.
            if windowChromeVisible && !store.sidebarVisible {
                WindowDragArea()
                    .frame(width: store.windowButtons.trailing + 10, height: store.windowButtons.center * 2)
                    .ignoresSafeArea()
            }
        }
        .background(WindowControls(visible: windowChromeVisible))
        .background(WindowButtonsFrame { center, trailing in
            if store.windowButtons != (center, trailing) { store.windowButtons = (center, trailing) }
        })
        .overlay(alignment: .top) {
            if docked {
                WindowDragArea()
                    .frame(height: 8)
                    .padding(.leading, store.sidebarWidth)
                    .ignoresSafeArea()
            }
        }
        .background(OpeningTrigger(store: store))
        .sheet(item: Bindable(store).feedback, onDismiss: { store.feedbackContext = nil }) {
            FeedbackView(kind: $0, context: store.feedbackContext).environment(store)
        }
        .onChange(of: store.activeID) { previous, _ in
            LoginAssistant.shared.dismiss()
            store.extensions.activeChanged(from: previous)
        }
        .onAppear {
            monitor.install(store)
            NSApp.windows.forEach { $0.acceptsMouseMovedEvents = true }
            store.checkLaunch()
        }
    }
}

struct EmptyStart: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack {
            Aurora(intensity: 0.3)
            VStack(spacing: 0) {
                OrbiteLight()
                    .frame(width: 220, height: 160)
                    .scaleEffect(0.7)
                Text(store.fils.isEmpty ? "Ouvre ton premier fil" : "Aucune page ouverte")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.6)
                    .padding(.top, 8)
                Text("Appuie sur ⌘T et tape un sujet ou une adresse : Elio l’ouvre dans un nouveau fil.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
        }
    }
}
