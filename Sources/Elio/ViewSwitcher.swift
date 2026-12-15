import SwiftUI

enum BrowseView: CaseIterable {
    case page, fils, frise

    var title: String {
        switch self {
        case .page: "Page"
        case .fils: "Onglets"
        case .frise: "Historique"
        }
    }

    var symbol: String {
        switch self {
        case .page: "macwindow"
        case .fils: "square.grid.2x2"
        case .frise: "clock.arrow.trianglehead.counterclockwise.rotate.90"
        }
    }

    var shortcut: String {
        switch self {
        case .page: "échap"
        case .fils: "⇧⌘F"
        case .frise: "⌘Y"
        }
    }
}

extension Store {
    var currentView: BrowseView { showFrise ? .frise : showFils ? .fils : .page }

    func show(_ view: BrowseView) {
        guard view != currentView else { return }
        switch view {
        case .page:
            if showFrise { closeFrise() } else { closeFils(to: activeID) }
        case .fils:
            if showFrise {
                // Straight from one overview to the other: no zoom out of a page that is not on screen.
                withAnimation(.easeInOut(duration: 0.25)) {
                    showFrise = false
                    showFils = true
                }
                onboard(.friseClosed)
                onboard(.filsOpened)
            } else {
                openFils()
            }
        case .frise:
            if showFils { onboard(.filsClosed) }
            openFrise()
        }
    }
}

struct ViewSwitcher: View {
    @Environment(Store.self) private var store
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(BrowseView.allCases, id: \.self) { view in
                let selected = store.currentView == view
                Button {
                    store.show(view)
                } label: {
                    Label(view.title, systemImage: view.symbol)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Color.raised)
                                    .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
                                    .matchedGeometryEffect(id: "selection", in: selection)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help("\(view.title) (\(view.shortcut))")
            }
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy(duration: 0.25), value: store.currentView)
    }
}
