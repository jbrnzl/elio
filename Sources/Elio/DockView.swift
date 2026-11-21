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

// The threads view keeps its own small bar at the bottom.
struct DockView: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 6) {
            Button { store.toggleCouche(.newFil) } label: {
                Label("Nouveau fil", systemImage: "plus")
            }
            Text("\(Store.count(store.threads.count, "fil")) · pince ou échap pour revenir")
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

// The bar runs across the top of the page, or sits above the focused side in split view.
struct TopDock: View {
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var systemScheme
    let docked: Bool
    let insets: EdgeInsets

    static let height: CGFloat = 52
    static let compactHeight: CGFloat = 24
    // The window's own corner radius: the page's corners are the same curve.
    static let pageRadius: CGFloat = 26

    static func pageShape(radius: CGFloat, leadingOnly: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, bottomTrailingRadius: leadingOnly ? 0 : radius,
                               topTrailingRadius: leadingOnly ? 0 : radius, style: .continuous)
    }

    static func lane(pageWidth: CGFloat, split: Split?, sideMargin: CGFloat) -> (midX: CGFloat, maxWidth: CGFloat) {
        guard let split else { return (pageWidth / 2, max(pageWidth - 2 * sideMargin, 0)) }
        let pane = split.focusedPane(in: pageWidth)
        let margin = pane.minX == 0 ? max(44, sideMargin) : 44
        return (pane.minX + pane.width / 2, max(pane.width - 2 * margin, 0))
    }

    var body: some View {
        let split = store.splitPartner == nil ? nil : store.split
        let expanded = store.dockShown || split != nil
        let session = store.activeSession
        let scheme: ColorScheme = split == nil ? ((session?.pageColor ?? .windowBackgroundColor).isDark ? .dark : .light) : docked ? .dark : systemScheme
        GeometryReader { proxy in
            let pane = split?.focusedPane(in: proxy.size.width) ?? (minX: 0, width: proxy.size.width)
            let lane = Self.lane(pageWidth: proxy.size.width, split: split, sideMargin: docked ? 0 : store.windowButtons.trailing + 4)
            let laneInset = lane.midX - lane.maxWidth / 2 - pane.minX
            ZStack {
                if split == nil {
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        Color(nsColor: session?.pageColor ?? .windowBackgroundColor).opacity(expanded ? 0.82 : 0.55)
                    }
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(.primary.opacity(expanded ? 0.08 : 0)).frame(height: 0.5)
                    }
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: docked ? Self.pageRadius : 0, style: .continuous))
                    .environment(\.colorScheme, scheme)
                    .allowsHitTesting(false)
                }
                // The bar's empty space moves the window; its controls do not.
                WindowDragArea()
                // Both bars stay in the window and trade their opacity: an AppKit host made or dropped on the way pops in and out.
                StaysPut { CompactBar().environment(store).environment(\.colorScheme, scheme) }
                    .opacity(expanded ? 0 : 1)
                    .allowsHitTesting(!expanded)
                HStack(spacing: 8) {
                    StaysPut { BarLeading().environment(store).environment(\.colorScheme, scheme) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    StaysPut { AddressPill().environment(store).environment(\.colorScheme, scheme) }
                        .frame(maxWidth: min(max(lane.maxWidth * 0.46, 200), 560))
                        .layoutPriority(1)
                    StaysPut { BarTrailing().environment(store).environment(\.colorScheme, scheme) }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, laneInset + 8)
                .opacity(expanded ? 1 : 0)
                // Folded, the controls wait above the window's edge, out of every click's way.
                .offset(y: expanded ? 0 : -Self.height)
                .allowsHitTesting(expanded)
            }
            .frame(width: pane.width, height: expanded ? Self.height : Self.compactHeight)
            .offset(x: pane.minX)
        }
        .padding(insets)
        .animation(.spring(duration: 0.35, bounce: 0.1), value: expanded)
        .onChange(of: store.activeSession?.url) { store.scrolledAway = false }
    }
}

private struct BarLeading: View {
    @Environment(Store.self) private var store

    var body: some View {
        let session = store.navigatedSession
        HStack(spacing: 8) {
            BarButton(icon: "sidebar.left", help: store.sidebarPinned ? "Laisser la barre latérale se cacher (⌘S)" : "Garder la barre latérale ouverte (⌘S)") {
                store.sidebarPinned.toggle()
            }
            HStack(spacing: 0) {
                BarButton(icon: "chevron.left", help: "Page précédente (⌘[)", bare: true) { session?.webView.goBack() }
                    .disabled(session?.canGoBack != true)
                BarButton(icon: "chevron.right", help: "Page suivante (⌘])", bare: true) { session?.webView.goForward() }
                    .disabled(session?.canGoForward != true)
            }
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }
}

private struct AddressPill: View {
    @Environment(Store.self) private var store
    @State private var hover = false

    var body: some View {
        let session = store.activeSession
        HStack(spacing: 0) {
            Menu { PageActions() } label: {
                GlyphIcon(glyph: .sliders)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(IconButtonStyle(width: 34, height: 28))
            .fixedSize()
            .help("Actions de la page")
            Button { session == nil ? store.toggleCouche(.newFil) : store.editURL() } label: {
                Text(session?.url?.shortHost ?? "Rechercher ou saisir une adresse")
                    .fontWeight(.medium)
                    .foregroundStyle(session?.url == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(store.activeFil?.title ?? "")
            .overlay(alignment: .trailing) { AddressButtons(hover: hover) }
            Button {
                if session?.isLoading == true { session?.webView.stopLoading() } else { session?.webView.reload() }
            } label: {
                Image(systemName: session?.isLoading == true ? "xmark" : "arrow.clockwise").font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(IconButtonStyle(width: 34, height: 28))
            .disabled(session == nil)
            .help(session?.isLoading == true ? "Arrêter" : "Recharger (⌘R)")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 4)
        .frame(height: 36)
        .overlay(alignment: .bottom) { LoadingLine(session: session).padding(.horizontal, 16) }
        .glassEffect(.regular.interactive(), in: .capsule)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// Come up on the address while the pointer is over it; the shield stays while the site's ads are let through.
struct AddressButtons: View {
    @Environment(Store.self) private var store
    let hover: Bool

    static func showsBlocker(site: String?, enabled: Bool, allowed: Bool, hover: Bool) -> Bool {
        site != nil && enabled && (hover || allowed)
    }

    var body: some View {
        let url = store.activeSession?.url
        let blocker = ContentBlocker.shared
        let allowed = blocker.isAllowed(url)
        HStack(spacing: 0) {
            if Self.showsBlocker(site: ContentBlocker.site(of: url), enabled: blocker.enabled, allowed: allowed, hover: hover) {
                Button { store.toggleBlocking() } label: {
                    Image(systemName: allowed ? "shield.slash" : "shield.lefthalf.filled").font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(width: 30, height: 28))
                .help(allowed ? "Pubs autorisées sur ce site : les bloquer à nouveau" : "Pubs bloquées sur ce site : les autoriser")
                .transition(.opacity)
            }
            if hover, url != nil { CopyLinkButton().transition(.opacity) }
        }
    }
}

struct CopyLinkButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        Button { store.copyURL() } label: {
            Image(systemName: "link").font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(IconButtonStyle(width: 30, height: 28))
        .help("Copier le lien (⇧⌘C)")
    }
}

private struct BarTrailing: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 2) {
            if store.downloadsInBar { DownloadsButton() }
            if store.extensions.enabled.isEmpty {
                Button { store.extensions.showManager() } label: {
                    GlyphIcon(glyph: .puzzle)
                }
                .buttonStyle(IconButtonStyle(width: 30, height: 28))
                .help("Gérer les extensions")
            }
            ForEach(store.extensions.enabled, id: \.uniqueIdentifier) { context in
                ExtensionButton(extensions: store.extensions, context: context)
            }
        }
        .font(.system(size: 13))
        .buttonStyle(.plain)
        .padding(.horizontal, 5)
        .frame(height: 36)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

private struct CompactBar: View {
    @Environment(Store.self) private var store

    var body: some View {
        let session = store.activeSession
        Button { store.scrolledAway = false } label: {
            Text(session?.url?.shortHost ?? "")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minWidth: 120)
                .frame(height: TopDock.compactHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Afficher la barre")
        .overlay(alignment: .bottom) { LoadingLine(session: session) }
    }
}

struct PageActions: View {
    @Environment(Store.self) private var store

    var body: some View {
        let none = store.activeSession == nil
        Button("Copier le lien de la page") { store.copyURL() }.disabled(none)
        Button("Mode lecture") { store.toggleReader() }.disabled(none)
        if let site = ContentBlocker.site(of: store.activeSession?.url), ContentBlocker.shared.enabled {
            Toggle("Bloquer les pubs sur \(site)", isOn: Binding(get: { !ContentBlocker.shared.isAllowed(store.activeSession?.url) },
                                                                 set: { _ in store.toggleBlocking() }))
        }
        Divider()
        Button("Vue des fils") { store.openFils() }
        Button("Frise du temps") { store.openFrise() }
        if store.splitPartner != nil {
            Divider()
            Button("Échanger les côtés") { store.swapSplitSides() }
        }
        Divider()
        BarPlaceMenu()
    }
}

struct BarPlaceMenu: View {
    @Environment(Store.self) private var store

    var body: some View {
        Menu("Barre d’adresse") {
            ForEach(Store.BarPlace.allCases, id: \.self) { place in
                Toggle(place.title, isOn: Binding(get: { store.barPlace == place }, set: { if $0 { store.setBarPlace(place) } }))
            }
        }
    }
}

struct LoadingLine: View {
    let session: FilSession?

    var body: some View {
        if let session, session.isLoading {
            GeometryReader { geo in
                Capsule()
                    .fill(.primary.opacity(0.45))
                    .frame(width: max(12, geo.size.width * session.progress), height: 2)
                    .animation(.easeOut(duration: 0.2), value: session.progress)
            }
            .frame(height: 2)
            .padding(.bottom, 1)
        }
    }
}

private struct BarButton: View {
    let icon: String
    let help: String
    var bare = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let button = Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: icon.hasPrefix("chevron") ? 18 : 16))
                .foregroundStyle(enabled ? .primary : .tertiary)
                .frame(width: 36, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        if bare {
            button
        } else {
            button.glassEffect(.regular.interactive(), in: .circle)
        }
    }
}

extension URL {
    // The site's name as shown in the bar: without the « www. » that says nothing.
    var shortHost: String? {
        host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }
}

extension NSColor {
    var isDark: Bool {
        guard let color = usingColorSpace(.sRGB) else { return false }
        return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent < 0.5
    }
}
