import AppKit
import SwiftUI
import WebKit

@MainActor
@Observable
final class Store {
    var fils: [Fil] = []
    var activeID: UUID?
    var coucheVisible = false
    var coucheMode = CoucheMode.normal
    var coucheQuery = ""
    var coucheSelection = 0
    var showFils = false
    var flipping = false
    var snapshots: [UUID: NSImage] = [:]

    @ObservationIgnored private var sessions: [UUID: FilSession] = [:]
    @ObservationIgnored private let configuration = WKWebViewConfiguration()
    @ObservationIgnored private let folder = URL.applicationSupportDirectory.appending(path: "Trame", directoryHint: .isDirectory)
    @ObservationIgnored var pinch: CGFloat = 0
    @ObservationIgnored var pinchHandled = false

    private static let springy = Animation.spring(duration: 0.5, bounce: 0.15)
    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.unitsStyle = .short
        return f
    }()

    init() {
        try? FileManager.default.createDirectory(at: folder.appending(path: "snapshots"), withIntermediateDirectories: true)
        load()
        if let id = activeID { _ = session(for: id) }
        if fils.isEmpty {
            coucheMode = .newFil
            coucheVisible = true
        }
    }

    var activeFil: Fil? { fils.first { $0.id == activeID } }
    var activeSession: FilSession? { activeID.flatMap { sessions[$0] } }

    func session(for id: UUID) -> FilSession {
        if let s = sessions[id] { return s }
        let s = FilSession(filID: id, configuration: configuration)
        s.onFinish = { [weak self] s in self?.didFinish(s) }
        sessions[id] = s
        if let url = fils.first(where: { $0.id == id })?.currentURL { s.load(url) }
        return s
    }

    // MARK: Fils

    func newFil(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.url(from: text) else { return }
        var fil = Fil(title: Self.isAddress(text) ? (url.host() ?? text) : text.prefix(1).uppercased() + text.dropFirst())
        fil.currentURL = url
        fils.insert(fil, at: 0)
        _ = session(for: fil.id)
        activeID = fil.id
        save()
    }

    func open(_ input: String) {
        guard let id = activeID else { return newFil(input) }
        guard let url = Self.url(from: input) else { return }
        session(for: id).load(url)
    }

    func openVisit(_ visit: Visit, in filID: UUID) {
        activate(filID)
        let s = session(for: filID)
        if s.webView.url != visit.url { s.load(visit.url) }
    }

    func activate(_ id: UUID) {
        _ = session(for: id)
        activeID = id
        save()
    }

    func delete(_ id: UUID) {
        fils.removeAll { $0.id == id }
        sessions[id] = nil
        snapshots[id] = nil
        try? FileManager.default.removeItem(at: snapshotURL(id))
        if activeID == id {
            activeID = nil
            if let next = fils.first?.id { activate(next) }
        }
        save()
    }

    private func didFinish(_ s: FilSession) {
        guard let url = s.webView.url, let i = fils.firstIndex(where: { $0.id == s.filID }) else { return }
        let title = s.webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? url.host() ?? url.absoluteString
        fils[i].currentURL = url
        fils[i].updatedAt = .now
        fils[i].visits.removeAll { $0.url == url }
        fils[i].visits.append(Visit(url: url, title: title, date: .now))
        save()
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            await snapshot(s.filID)
        }
    }

    // MARK: Couche

    func toggleCouche(_ mode: CoucheMode = .normal) {
        withAnimation(.spring(duration: 0.32, bounce: 0.2)) {
            if coucheVisible && coucheMode == mode {
                coucheVisible = false
            } else {
                coucheMode = mode
                coucheQuery = ""
                coucheSelection = 0
                coucheVisible = true
            }
        }
    }

    func closeCouche() {
        withAnimation(.spring(duration: 0.28, bounce: 0.1)) { coucheVisible = false }
    }

    func moveSelection(_ delta: Int) {
        let count = coucheRows.count
        guard count > 0 else { return }
        coucheSelection = min(max(coucheSelection + delta, 0), count - 1)
    }

    func runSelected() {
        let rows = coucheRows
        guard rows.indices.contains(coucheSelection) else { return }
        run(rows[coucheSelection].action)
    }

    func run(_ action: CoucheAction) {
        closeCouche()
        coucheQuery = ""
        switch action {
        case .open(let text):
            closeFils(to: activeID)
            open(text)
        case .newFil(let text):
            closeFils(to: nil)
            newFil(text)
        case .visit(let visit, let id):
            closeFils(to: id)
            openVisit(visit, in: id)
        case .fil(let id):
            if showFils { closeFils(to: id) } else { activate(id) }
        case .fils:
            openFils()
        }
    }

    var coucheRows: [CoucheRow] {
        let q = coucheQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = Self.isAddress(q)
        if coucheMode == .newFil {
            guard !q.isEmpty else { return [] }
            return [CoucheRow(id: "new", icon: "plus", title: "Nouveau fil « \(q) »",
                              detail: address ? "Ouvre \(q)" : "Commence par une recherche DuckDuckGo", badge: "Créer", action: .newFil(q))]
        }
        var rows: [CoucheRow] = []
        if q.isEmpty {
            if let fil = activeFil {
                let current = activeSession?.url
                rows += fil.visits.reversed().filter { $0.url != current }.prefix(5).map { visitRow($0, in: fil) }
            }
            rows += fils.filter { $0.id != activeID }.prefix(3).map(filRow)
            rows.append(CoucheRow(id: "fils", icon: "square.grid.2x2", title: "Voir tous mes fils", badge: "⇧⌘F", action: .fils))
            return rows
        }
        rows.append(CoucheRow(id: "direct", icon: address ? "arrow.right" : "magnifyingglass",
                              title: address ? "Ouvrir \(q)" : "Chercher « \(q) »",
                              detail: activeFil.map { "Dans le fil « \($0.title) »" }, badge: "Direct", action: .open(q)))
        let words = Self.fold(q).split(separator: " ").map(String.init)
        let matches = { (text: String) in words.allSatisfy(Self.fold(text).contains) }
        var found = 0
        for fil in fils {
            for visit in fil.visits.reversed() where found < 6 && matches(visit.title + " " + visit.url.absoluteString) {
                rows.append(visitRow(visit, in: fil))
                found += 1
            }
        }
        rows += fils.filter { $0.id != activeID && matches($0.title) }.map(filRow)
        rows.append(CoucheRow(id: "new", icon: "plus", title: "Nouveau fil « \(q) »", badge: "Créer", action: .newFil(q)))
        return rows
    }

    private func visitRow(_ visit: Visit, in fil: Fil) -> CoucheRow {
        let host = visit.url.host() ?? ""
        let when = Self.relative.localizedString(for: visit.date, relativeTo: .now)
        let detail = fil.id == activeID ? "\(host) · \(when)" : "\(fil.title) · \(host)"
        return CoucheRow(id: "v-\(visit.id)", icon: "clock.arrow.circlepath", title: visit.title, detail: detail,
                         badge: fil.id == activeID ? nil : "Autre fil", action: .visit(visit, fil.id))
    }

    private func filRow(_ fil: Fil) -> CoucheRow {
        CoucheRow(id: "f-\(fil.id)", icon: "square.stack", title: fil.title,
                  detail: "\(Self.count(fil.visits.count, "page")) · \(Self.relative.localizedString(for: fil.updatedAt, relativeTo: .now))",
                  badge: "Fil", action: .fil(fil.id))
    }

    func relativeDate(_ date: Date) -> String {
        Self.relative.localizedString(for: date, relativeTo: .now)
    }

    static func count(_ n: Int, _ word: String) -> String {
        "\(n) \(word)\(n > 1 ? "s" : "")"
    }

    // MARK: Vue des fils

    func toggleFils() {
        if showFils { closeFils(to: activeID) } else { openFils() }
    }

    func openFils() {
        guard !showFils else { return }
        closeCouche()
        Task {
            if let id = activeID { await snapshot(id) }
            flipping = true
            try? await Task.sleep(for: .milliseconds(20))
            withAnimation(Self.springy) {
                showFils = true
                flipping = false
            }
        }
    }

    func closeFils(to id: UUID?) {
        guard showFils else { return }
        if let id { activate(id) }
        withAnimation(Self.springy) {
            showFils = false
            flipping = id != nil
        }
        Task {
            try? await Task.sleep(for: .milliseconds(560))
            flipping = false
        }
    }

    // MARK: Snapshots

    func snapshot(_ id: UUID) async {
        guard let s = sessions[id], s.webView.window != nil,
              let image = try? await s.webView.takeSnapshot(configuration: nil) else { return }
        snapshots[id] = image
        writeSnapshot(image, id)
    }

    private func snapshotURL(_ id: UUID) -> URL {
        folder.appending(path: "snapshots/\(id.uuidString).jpg")
    }

    private func writeSnapshot(_ image: NSImage, _ id: UUID) {
        guard image.size.width > 0 else { return }
        let width = 1000.0
        let height = (image.size.height * width / image.size.width).rounded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: snapshotURL(id))
    }

    // MARK: Persistence

    private struct Saved: Codable {
        var fils: [Fil]
        var activeID: UUID?
    }

    private var dataURL: URL { folder.appending(path: "fils.json") }

    private func load() {
        guard let data = try? Data(contentsOf: dataURL),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        fils = saved.fils
        activeID = saved.activeID ?? saved.fils.first?.id
        for fil in fils {
            if let image = NSImage(contentsOf: snapshotURL(fil.id)) { snapshots[fil.id] = image }
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Saved(fils: fils, activeID: activeID)) else { return }
        try? data.write(to: dataURL, options: .atomic)
    }

    // MARK: Input

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    static func isAddress(_ s: String) -> Bool {
        !s.isEmpty && !s.contains(" ") && (s.contains("://") || s.contains(".") || s.hasPrefix("localhost"))
    }

    static func url(from input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if isAddress(text) {
            return URL(string: text.contains("://") ? text : (text.hasPrefix("localhost") ? "http://" : "https://") + text)
        }
        var components = URLComponents(string: "https://duckduckgo.com/")!
        components.queryItems = [URLQueryItem(name: "q", value: text)]
        return components.url
    }
}
