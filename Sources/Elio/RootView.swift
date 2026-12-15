import SwiftUI
import Translation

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

    private var split: Bool { store.splitPartner != nil }

    // Alone, the page runs to the window's edges with the bar over it; in split view the bar sits above the two pages.
    private var pageInsets: EdgeInsets {
        let top = !split ? 0 : store.barInSidebar ? (docked ? 8 : 0) : TopDock.height
        guard docked else { return EdgeInsets(top: top, leading: 0, bottom: 1, trailing: 0) }
        return EdgeInsets(top: top, leading: store.sidebarWidth, bottom: split ? 8 : 0, trailing: split ? 8 : 0)
    }

    private var pageRadius: CGFloat { docked ? (split ? 10 : TopDock.pageRadius) : 0 }

    var body: some View {
        ZStack {
            SidebarMaterial()
            // Anything clickable that fills the window leaves the whole title bar band to window dragging, page included.
            Group {
                // The active space's color tints the frame around the page, like Arc.
                SpaceFill(space: store.activeSpace, opacity: 0.16, base: true)
                    .environment(\.colorScheme, .dark)
                    .animation(.easeInOut(duration: 0.3), value: store.activeSpaceID)
                Color(nsColor: .windowBackgroundColor)
                    .opacity(docked ? 0 : 1)
            }
            .allowsHitTesting(false)

            Group {
                if let session = store.activeSession {
                    Group {
                        if let partner = store.splitPartner, let split = store.split {
                            SplitPages(focused: session, partner: partner, split: split, docked: docked)
                        } else {
                            PageView(session: session, cornerRadius: pageRadius, underBar: true)
                                .id(session.filID)
                        }
                    }
                    .opacity(store.showFils || store.showFrise || store.flipping ? 0 : 1)
                    .allowsHitTesting(!store.showFils && !store.showFrise)
                } else if !store.showFils && !store.showFrise {
                    EmptyStart()
                }
            }
            .transaction { if $0.promotingPeek { $0.animation = nil } }
            // The web view rounds its own layer: a SwiftUI clip mask keeps its old size when the page grows back.
            .background {
                TopDock.pageShape(radius: pageRadius, leadingOnly: true)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(docked ? 0.16 : 0), radius: 5, y: 1)
                    .opacity(store.splitPartner == nil ? 1 : 0)
            }
            // So would the page covering the whole window: it stops 1 pt short, over its own color.
            .padding(pageInsets)
            .background(alignment: .bottom) {
                if !docked, let session = store.activeSession {
                    Color(nsColor: session.pageColor)
                        .frame(height: 1)
                        .allowsHitTesting(false)
                }
            }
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
                    // The threads view keeps its bar at the bottom: the view switcher holds the top.
                    if store.showFils {
                        DockView()
                    }
                }
                .padding(.leading, pageInset)
                .padding(.horizontal, 12)
                .padding(.bottom, 14)

                if !store.showFils && store.peek == nil && !store.barInSidebar {
                    TopDock(docked: docked, insets: EdgeInsets(top: 0, leading: pageInsets.leading, bottom: 0, trailing: pageInsets.trailing))
                        .transition(.opacity.combined(with: .offset(y: -TopDock.height)))
                }
            }

            let logins = LoginAssistant.shared
            if logins.offer != nil || logins.saveOffer != nil, !store.showFils, !store.showFrise, !store.coucheVisible {
                StaysPut { LoginOfferPill(assistant: logins).environment(store) }
                    .padding(.top, 10 + (store.showFils ? 0 : split && !store.barInSidebar ? TopDock.height : store.barHeight))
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
                    .padding(store.showFrise ? .top : .bottom, store.showFrise ? 64 : (store.toast == nil ? 24 : 64))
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

            if let switcher = store.switcher, switcher.shown {
                TabSwitcherView(switcher: switcher)
                    .padding(.leading, pageInset)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
                    .zIndex(9)
            }

            if let flash = store.spaceFlash {
                SpaceFlashView(space: flash.space)
                    .id(flash.id)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                    .allowsHitTesting(false)
                    .zIndex(9)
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
        .background(OpeningTrigger(store: store))
        .translationTask(store.translation.configuration) { session in await store.translation.run(session) }
        .background(WindowReader { window in
            store.window = window
            if let window { DispatchQueue.main.async { WindowCascade.place(window) } }
        })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if note.object as? NSWindow === store.window { store.cancelCycle() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if !store.isPrivate, let window = store.window, note.object as? NSWindow === window { store.extensions.windowFocused(store) }
        }
        .focusedSceneValue(\.store, store)
        .sheet(item: Bindable(store).feedback, onDismiss: { store.feedbackContext = nil }) {
            FeedbackView(kind: $0, context: store.feedbackContext).environment(store)
        }
        .sheet(isPresented: Bindable(store).whatsNewShown) { WhatsNewView() }
        .modifier(ClearDataConfirmation(isPresented: Bindable(store).confirmingClearData) { store.clearBrowsingData() })
        .onChange(of: store.activeID) { previous, _ in
            store.scrolledAway = false
            if let peek = store.peek, peek.sourceID != store.activeID, peek.sourceID != store.split?.otherID { store.closePeek() }
            LoginAssistant.shared.dismiss()
            if !store.isPrivate { store.extensions.activeChanged(in: store, from: previous) }
            store.splitActiveChanged(from: previous)
            if !store.library.closedPRs.isEmpty { Task { store.pruneClosedPRs() } }
            PictureInPicture.shared.activeChanged(from: previous.flatMap { store.sessions[$0] }, to: store.activeSession, partner: store.splitPartner)
        }
        .onChange(of: store.fils) { store.pruneSplit() }
        .onChange(of: store.activeSpaceID) { store.restoreSplit() }
        .onAppear {
            store.restoreSplit()
            monitor.install(store)
            NSApp.windows.forEach { $0.acceptsMouseMovedEvents = true }
            store.checkLaunch()
        }
    }
}

// Like the Desktop switch on macOS: the space reached while carrying a fil, big and brief.
struct SpaceFlashView: View {
    let space: Space

    var body: some View {
        VStack(spacing: 8) {
            Text(space.emoji ?? String(space.name.prefix(1)))
                .font(.system(size: 44))
            Text(space.name)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
        }
        .frame(minWidth: 140)
        .padding(.horizontal, 26)
        .padding(.vertical, 20)
        .background {
            ZStack {
                Rectangle().fill(.regularMaterial)
                SpaceFill(space: space, opacity: 0.35)
            }
            .clipShape(.rect(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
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
                Text(store.fils.isEmpty ? "Ouvre ton premier onglet" : "Aucune page ouverte")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.6)
                    .padding(.top, 8)
                Text("Appuie sur ⌘T et tape une adresse ou une recherche : Elio l’ouvre dans un nouvel onglet.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
        }
    }
}
