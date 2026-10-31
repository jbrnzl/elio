import SwiftUI

struct ReaderOverlay: View {
    @Environment(Store.self) private var store
    let session: FilSession?

    var body: some View {
        if let session, let page = session.reader, !store.showFils, !store.showFrise {
            ReaderView(session: session, page: page)
                .transition(.opacity)
        }
    }
}

struct ReaderView: View {
    @Environment(Store.self) private var store
    let session: FilSession
    let page: ReaderPage
    @State private var summary: AnswerModel?
    @State private var images: URLSession?

    var body: some View {
        ScrollViewReader { proxy in
            content
                .onChange(of: session.readerHit) {
                    guard let hit = session.readerHit else { return }
                    withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(hit, anchor: .center) }
                }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.openURL, OpenURLAction { url in
            session.reader = nil
            session.load(url)
            return .handled
        })
        .onChange(of: page) { summary?.cancel(); summary = nil }
        .onDisappear { summary?.cancel() }
        .task(id: session.filID) { images = await Reader.imageSession(for: session.webView) }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.bottom, 28)
                Text(page.title)
                    .font(.system(size: 34, weight: .bold, design: .serif))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                if let detail {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.top, 10)
                }
                if let summary {
                    AnswerBody(model: summary)
                        .padding(18)
                        .background(.background.secondary, in: .rect(cornerRadius: 16))
                        .padding(.top, 24)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                VStack(alignment: .leading, spacing: 18) {
                    if let hero = page.hero.flatMap(URL.init(string:)) {
                        ReaderImage(url: hero, alt: nil, loader: images, referer: page.url)
                    }
                    ForEach(page.blocks.indices, id: \.self) { index in
                        ReaderBlock(block: page.blocks[index], loader: images, referer: page.url, query: store.findVisible ? store.findQuery : "",
                                    isHit: session.readerHit == index)
                            .id(index)
                    }
                }
                .padding(.top, 30)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.top, 54)
            .padding(.bottom, 120)
            .frame(maxWidth: .infinity)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            FaviconView(url: page.url, title: page.site, size: 16)
            Text(page.site)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 12)
            if LocalAI.canOffer {
                Button(action: summarize) {
                    Label("Résumer", systemImage: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .raised(true, radius: 8)
                }
                .buttonStyle(.plain)
                .disabled(summary.map { $0.state == .thinking || $0.state == .streaming } ?? false)
                .help("Résumer avec le modèle local, sans connexion")
            }
            Button { store.toggleReader() } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(IconButtonStyle())
            .help("Quitter le mode lecture (⇧⌘R ou échap)")
        }
    }

    private var detail: String? {
        let date = page.published?.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "fr_FR")))
        let minutes = max(1, page.plainText.split(whereSeparator: \.isWhitespace).count / 230)
        let parts = [page.byline, date, "\(minutes) min de lecture"].compactMap { $0?.isEmpty == false ? $0 : nil }
        return parts.joined(separator: " · ")
    }

    private func summarize() {
        summary?.cancel()
        let model = AnswerModel(title: "Résumé de cette page")
        withAnimation(.spring(duration: 0.32, bounce: 0.2)) { summary = model }
        let entry = store.history.last { $0.url == page.url }
            ?? HistoryEntry(filID: session.filID, url: page.url, title: page.title, date: .now)
        let text = page.plainText
        model.run(question: "Résume la page [1] en 3 points courts.") { budget in
            [Source(number: 1, entry: entry, excerpt: String(text.prefix(budget)))]
        }
    }
}

private struct ReaderBlock: View {
    let block: ReaderPage.Block
    let loader: URLSession?
    let referer: URL
    let query: String
    let isHit: Bool

    private var text: AttributedString {
        var text = block.rich
        guard !query.isEmpty else { return text }
        var start = text.startIndex
        while start < text.endIndex,
              let found = text[start...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[found].backgroundColor = .yellow.opacity(isHit ? 0.75 : 0.3)
            start = found.upperBound
        }
        return text
    }

    var body: some View {
        switch block.kind {
        case .heading:
            Text(text)
                .font(.system(size: (block.level ?? 2) <= 2 ? 24 : (block.level == 3 ? 20 : 17), weight: .semibold))
                .padding(.top, 14)
                .textSelection(.enabled)
        case .paragraph:
            Text(text)
                .font(.system(size: 18, design: .serif))
                .lineSpacing(6)
                .textSelection(.enabled)
        case .item:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("•").foregroundStyle(.secondary)
                Text(text)
                    .lineSpacing(5)
                    .textSelection(.enabled)
            }
            .font(.system(size: 18, design: .serif))
            .padding(.leading, 4)
        case .quote:
            Text(text)
                .font(.system(size: 18, design: .serif))
                .italic()
                .lineSpacing(6)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.leading, 18)
                .overlay(alignment: .leading) {
                    Capsule().fill(.tertiary).frame(width: 3)
                }
        case .code:
            ScrollView(.horizontal) {
                Text(text)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(14)
            }
            .background(.background.secondary, in: .rect(cornerRadius: 10))
        case .image:
            if let url = block.src.flatMap(URL.init(string:)) {
                ReaderImage(url: url, alt: block.text, loader: loader, referer: referer)
            }
        case .caption:
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }
}

private struct ReaderImage: View {
    let url: URL
    let alt: String?
    let loader: URLSession?
    let referer: URL
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: 12))
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(alt ?? "")
            }
        }
        .task(id: loader == nil) {
            guard let loader, image == nil else { return }
            var request = URLRequest(url: url)
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
            guard let (data, _) = try? await loader.data(for: request) else { return }
            image = NSImage(data: data)
        }
    }
}
