import SwiftUI
import WebKit

@MainActor
@Observable
final class ContentBlocker {
    static let shared = ContentBlocker()

    private static let enabledKey = "contentBlockerEnabled"
    private static let allowedKey = "contentBlockerAllowed"
    private static let folder = AppFolder.url.appending(path: "ContentBlocker", directoryHint: .isDirectory)

    var enabled = UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            controllers.forEach(apply)
        }
    }
    private(set) var allowed = Set(UserDefaults.standard.stringArray(forKey: allowedKey) ?? [])
    private(set) var updated: Date?
    private(set) var updating = false
    private(set) var ruleCount = 0

    @ObservationIgnored private var lists: [WKContentRuleList] = []
    @ObservationIgnored private var installed: [ObjectIdentifier: [WKContentRuleList]] = [:]
    @ObservationIgnored private var controllers: [WKUserContentController] = []
    @ObservationIgnored private var silentAdScripts: Set<String> = []
    @ObservationIgnored private let adsTrace = AdsTrace()
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var waiting: [() -> Void] = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private let youTubeTrace = ProcessInfo.processInfo.environment["ELIO_YOUTUBE_TRACE"].map { YouTubeTrace(file: $0) }
    @ObservationIgnored private let youTubeWalls = YouTubeTrace(file: YouTubeTrace.wallLog)
    @ObservationIgnored private let store = WKContentRuleListStore(url: folder.appending(path: "compiled"))!

    private struct State: Codable {
        var version: Int
        var chunks: [String]
        var updated: Date?
        var etags: [String: String] = [:]
    }

    @ObservationIgnored private var state: State?
    @ObservationIgnored private var cosmetics = Task { GenericCosmetics() }
    @ObservationIgnored private lazy var cosmeticsHandler = GenericCosmeticsHandler { [weak self] tokens, first, url in
        await self?.cosmeticCSS(tokens: tokens, first: first, url: url)
    }

    private var rulesFolder: URL { Self.folder.appending(path: "rules") }
    private var rawFolder: URL { Self.folder.appending(path: "raw") }
    private var stateFile: URL { Self.folder.appending(path: "state.json") }

    func start() {
        guard !started else { return }
        started = true
        for folder in [rulesFolder, rawFolder] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        state = (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        updated = state?.updated
        Task {
            try? await Task.sleep(for: .seconds(8))
            finishStartup()
        }
        Task {
            await loadLists()
            finishStartup()
            while true {
                await updateIfDue()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    // Pages wait for the rules so the first page of a launch is blocked too; a first launch ever compiles for ~4 s.
    func whenReady(_ action: @escaping () -> Void) {
        if ready { action() } else { waiting.append(action) }
    }

    private func finishStartup() {
        guard !ready else { return }
        ready = true
        waiting.forEach { $0() }
        waiting = []
    }

    func install(in controller: WKUserContentController) {
        controllers.append(controller)
        controller.addScriptMessageHandler(cosmeticsHandler, contentWorld: GenericCosmetics.world, name: "elioCosmetic")
        apply(to: controller)
    }

    private func apply(to controller: WKUserContentController) {
        let key = ObjectIdentifier(controller)
        installed[key]?.forEach(controller.remove)
        let wanted = enabled ? lists : []
        wanted.forEach(controller.add)
        installed[key] = wanted
        let others = controller.userScripts.filter {
            ![Self.youTubeScript, YouTubeTrace.wallScript, GenericCosmetics.script, AdsTrace.script].contains($0.source) && !silentAdScripts.contains($0.source)
        }
        controller.removeAllUserScripts()
        if AdsTrace.enabled {
            controller.addUserScript(WKUserScript(source: AdsTrace.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
            controller.removeScriptMessageHandler(forName: AdsTrace.name, contentWorld: .page)
            controller.add(adsTrace, contentWorld: .page, name: AdsTrace.name)
        }
        if enabled {
            controller.addUserScript(WKUserScript(source: GenericCosmetics.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: GenericCosmetics.world))
            if let silent = SilentAds.script(skipping: { self.isAllowed(URL(string: "https://" + $0)) }) {
                silentAdScripts.insert(silent)
                controller.addUserScript(WKUserScript(source: silent, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
            }
        }
        if enabled && !isAllowed(URL(string: "https://www.youtube.com")) {
            controller.addUserScript(WKUserScript(source: Self.youTubeScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
            controller.addUserScript(WKUserScript(source: YouTubeTrace.wallScript, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: YouTubeTrace.world))
        }
        controller.removeScriptMessageHandler(forName: YouTubeTrace.wallName, contentWorld: YouTubeTrace.world)
        controller.add(youTubeWalls, contentWorld: YouTubeTrace.world, name: YouTubeTrace.wallName)
        if let youTubeTrace {
            controller.removeScriptMessageHandler(forName: YouTubeTrace.name, contentWorld: .page)
            controller.add(youTubeTrace, contentWorld: .page, name: YouTubeTrace.name)
        }
        others.forEach(controller.addUserScript)
    }

    static func site(of url: URL?) -> String? {
        guard let host = url?.host()?.lowercased(), url?.scheme?.hasPrefix("http") == true else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private func cosmeticCSS(tokens: [String], first: Bool, url: URL?) async -> String? {
        guard enabled, !isAllowed(url) else { return nil }
        return await cosmetics.value.reply(tokens: tokens, first: first, url: url)
    }

    // Pages ask for these only once their DOM is ready, so the first page does not wait for them.
    private func loadCosmetics() {
        let file = rulesFolder.appending(path: FilterConverter.cosmeticFile)
        cosmetics = Task.detached(priority: .userInitiated) {
            GenericCosmetics(text: (try? String(contentsOf: file, encoding: .utf8)) ?? "")
        }
    }

    func isAllowed(_ url: URL?) -> Bool {
        guard let site = Self.site(of: url) else { return false }
        return allowed.contains { site == $0 || site.hasSuffix("." + $0) }
    }

    func toggle(_ url: URL?, then done: @escaping () -> Void) {
        guard let site = Self.site(of: url) else { return }
        if isAllowed(url) {
            allowed = allowed.filter { !(site == $0 || site.hasSuffix("." + $0)) }
        } else {
            allowed.insert(site)
        }
        saveAllowed()
        Task {
            await recompile()
            done()
        }
    }

    func remove(_ site: String) {
        allowed.remove(site)
        saveAllowed()
        Task { await recompile() }
    }

    private func saveAllowed() {
        UserDefaults.standard.set(allowed.sorted(), forKey: Self.allowedKey)
    }

    // MARK: Lists

    private func loadLists() async {
        if let state, state.version == FilterConverter.version {
            loadCosmetics()
            let found = await lookUp(state.chunks)
            if found.count == state.chunks.count && !found.isEmpty {
                use(found)
                countRules(state.chunks)
                return
            }
            if FileManager.default.fileExists(atPath: rulesFolder.appending(path: (state.chunks.first ?? "") + ".json").path) {
                await recompile()
                return
            }
        }
        if await convertRaw() { return }
        copyBundled()
        await recompile()
    }

    private func lookUp(_ ids: [String]) async -> [WKContentRuleList] {
        let tasks = ids.map { id in Task { try? await store.contentRuleList(forIdentifier: id) } }
        var found: [WKContentRuleList] = []
        for task in tasks {
            guard let list = await task.value else { return [] }
            found.append(list)
        }
        return found
    }

    private func copyBundled() {
        guard let bundled = Bundle.main.resourceURL?.appending(path: "Filters"),
              let files = try? FileManager.default.contentsOfDirectory(at: bundled, includingPropertiesForKeys: nil) else { return }
        let chunks = files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        clearRules()
        for file in chunks + [bundled.appending(path: FilterConverter.cosmeticFile)] {
            try? FileManager.default.copyItem(at: file, to: rulesFolder.appending(path: file.lastPathComponent))
        }
        saveState(chunks: chunks.map { $0.deletingPathExtension().lastPathComponent }, updated: nil)
    }

    private func clearRules() {
        for file in (try? FileManager.default.contentsOfDirectory(at: rulesFolder, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func saveState(chunks: [String], updated: Date?) {
        var next = state ?? State(version: FilterConverter.version, chunks: [])
        next.version = FilterConverter.version
        next.chunks = chunks
        next.updated = updated
        state = next
        self.updated = updated
        persistState()
    }

    private func persistState() {
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: stateFile, options: .atomic) }
    }

    private func recompile() async {
        guard let ids = state?.chunks, !ids.isEmpty else { return }
        let allow = allowed.isEmpty ? nil : FilterConverter.allowRule(for: Array(allowed))
        let folder = rulesFolder
        var tasks: [Task<WKContentRuleList?, Never>] = []
        for id in ids {
            guard let json = try? String(contentsOf: folder.appending(path: id + ".json"), encoding: .utf8) else { continue }
            let text = allow.map { FilterConverter.appending($0, to: json) } ?? json
            tasks.append(Task { try? await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: text) })
        }
        var fresh: [WKContentRuleList] = []
        for task in tasks { if let list = await task.value { fresh.append(list) } }
        guard !fresh.isEmpty else { return }
        loadCosmetics()
        use(fresh)
        countRules(ids)
    }

    private func use(_ fresh: [WKContentRuleList]) {
        lists = fresh
        controllers.forEach(apply)
    }

    private func countRules(_ ids: [String]) {
        let folder = rulesFolder
        Task.detached(priority: .utility) {
            let count = ids.reduce(0) { total, id in
                let text = (try? String(contentsOf: folder.appending(path: id + ".json"), encoding: .utf8)) ?? ""
                return total + text.components(separatedBy: "{\"trigger\"").count - 1
            }
            await MainActor.run { self.ruleCount = count }
        }
    }

    // MARK: Updates

    func updateIfDue() async {
        guard updated.map({ Date.now.timeIntervalSince($0) > 86_400 }) ?? true else { return }
        await update()
    }

    func update() async {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        var changed = false
        var complete = true
        for list in FilterList.all {
            var request = URLRequest(url: list.url, timeoutInterval: 30)
            let file = rawFolder.appending(path: list.id + ".txt")
            if FileManager.default.fileExists(atPath: file.path), let etag = state?.etags[list.id] {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            }
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse else { complete = false; continue }
            if http.statusCode == 304 { continue }
            guard http.statusCode == 200, data.count > 1000 else { complete = false; continue }
            try? data.write(to: file, options: .atomic)
            state?.etags[list.id] = http.value(forHTTPHeaderField: "ETag")
            changed = true
        }
        persistState()
        if changed || state?.updated == nil {
            guard await convertRaw() else { return }
        } else if complete {
            saveState(chunks: state?.chunks ?? [], updated: .now)
        }
    }

    private func convertRaw() async -> Bool {
        let raw = rawFolder
        let texts = FilterList.all.compactMap { try? String(contentsOf: raw.appending(path: $0.id + ".txt"), encoding: .utf8) }
        guard texts.count == FilterList.all.count else { return false }
        let (chunks, cosmetic) = await Task.detached(priority: .utility) { FilterConverter.convert(texts) }.value
        guard !chunks.isEmpty else { return false }
        clearRules()
        try? cosmetic.write(to: rulesFolder.appending(path: FilterConverter.cosmeticFile), atomically: true, encoding: .utf8)
        for chunk in chunks {
            try? chunk.json.write(to: rulesFolder.appending(path: chunk.id + ".json"), atomically: true, encoding: .utf8)
        }
        let old = Set(state?.chunks ?? []).subtracting(chunks.map(\.id))
        for id in old { try? await store.removeContentRuleList(forIdentifier: id) }
        saveState(chunks: chunks.map(\.id), updated: .now)
        await recompile()
        return true
    }
}

struct ContentBlockerSettings: View {
    @Bindable private var blocker = ContentBlocker.shared

    var body: some View {
        Form {
            Section {
                Toggle("Bloquer les pubs et les traqueurs", isOn: $blocker.enabled)
                LabeledContent("Règles", value: blocker.ruleCount.formatted())
                LabeledContent("Listes à jour") {
                    if blocker.updating {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(blocker.updated.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Version intégrée")
                    }
                }
                Button("Mettre à jour maintenant") { Task { await blocker.update() } }
                    .disabled(blocker.updating)
            } footer: {
                Text("Pour un site précis : ⌘L, puis tape « pub ».")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !blocker.allowed.isEmpty {
                Section("Sites sans blocage") {
                    ForEach(blocker.allowed.sorted(), id: \.self) { site in
                        HStack {
                            Text(site)
                            Spacer()
                            Button(role: .destructive) { blocker.remove(site) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                                .help("Réactiver le blocage")
                        }
                    }
                }
            }
            Section("Listes") {
                ForEach(FilterList.all) { list in
                    VStack(alignment: .leading, spacing: 1) {
                        Link(list.name, destination: list.url)
                        Text("\(list.author) · \(list.licence)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 480)
    }
}
