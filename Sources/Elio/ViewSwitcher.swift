import SwiftUI

enum BrowseView: CaseIterable {
    case page, frise

    var title: String {
        switch self {
        case .page: "Page"
        case .frise: "Historique"
        }
    }

    var symbol: String {
        switch self {
        case .page: "macwindow"
        case .frise: "clock.arrow.trianglehead.counterclockwise.rotate.90"
        }
    }

    var shortcut: String {
        switch self {
        case .page: "échap"
        case .frise: "⌘Y"
        }
    }
}

extension Store {
    var currentView: BrowseView { showFrise ? .frise : .page }

    func show(_ view: BrowseView) {
        guard view != currentView else { return }
        switch view {
        case .page: closeFrise()
        case .frise: openFrise()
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
