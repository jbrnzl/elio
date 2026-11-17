import Foundation
import WebKit

// A live folder's pull requests: the user's open ones and those waiting for their review, read from github.com
// with the session they are signed into in that space. No token: an off-screen page, as if they opened the list.
struct GitHubPR: Equatable {
    let key: String
    let url: URL
    let title: String
}

enum GitHubPRs {
    static let refreshEvery: Duration = .seconds(10 * 60)
    static let retryAfterFailure: Duration = .seconds(30 * 60)
    static let refreshOnOpenAfter: TimeInterval = 2 * 60

    // « acme » is an organization, « acme/web, acme/api » a list of repositories.
    static func qualifiers(scope: String) -> String {
        scope.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { $0.contains("/") ? "repo:\($0)" : "org:\($0)" }
            .joined(separator: " ")
    }

    // Search, not /pulls: its results are in the page itself. Drafts left out, as the user asked.
    static func queries(scope: String) -> [URL] {
        ["author:@me", "review-requested:@me"].compactMap { who in
            var parts = URLComponents(string: "https://github.com/search")!
            parts.queryItems = [URLQueryItem(name: "q", value: "is:open is:pr archived:false draft:false \(who) \(qualifiers(scope: scope))"),
                                URLQueryItem(name: "type", value: "pullrequests")]
            return parts.url
        }
    }

    // Every link on the page with its text, and who is signed in: the list's markup changes, links to pull requests don't.
    static let readPage = """
    (() => ({
      login: document.querySelector('meta[name="user-login"]')?.content || '',
      links: [...document.querySelectorAll('a[href]')].map(a => [a.getAttribute('href'), (a.textContent || '').trim()])
    }))()
    """

    static func key(of href: String) -> URL? {
        guard let url = URL(string: href, relativeTo: URL(string: "https://github.com")!)?.absoluteURL,
              url.host() == "github.com", url.query == nil, url.fragment == nil else { return nil }
        let parts = url.path().split(separator: "/")
        guard parts.count == 4, parts[2] == "pull", Int(parts[3]) != nil else { return nil }
        return URL(string: "https://github.com/\(parts[0])/\(parts[1])/pull/\(parts[3])")
    }

    // A pull request shows up through several links (title, comments count): its title is the longest text that is not a number.
    static func prs(from links: [[String]]) -> [GitHubPR] {
        var order: [URL] = []
        var titles: [URL: String] = [:]
        for link in links where link.count == 2 {
            guard let url = key(of: link[0]) else { continue }
            if titles[url] == nil {
                order.append(url)
                titles[url] = ""
            }
            let text = link[1].replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            if Int(text) == nil, text.count > titles[url]!.count { titles[url] = text }
        }
        return order.compactMap { url in
            guard let title = titles[url], !title.isEmpty else { return nil }
            return GitHubPR(key: url.absoluteString, url: url, title: title)
        }
    }

    static func isSignedOut(finalURL: URL?, login: String) -> Bool {
        let path = finalURL?.path() ?? ""
        return login.isEmpty || path.hasPrefix("/login") || path.hasPrefix("/session")
    }

    struct Plan: Equatable {
        var add: [GitHubPR] = []
        var retitle: [UUID: String] = [:]
        // Closed or merged: gone now, or once the user has left the page.
        var remove: [UUID] = []
        var keepUntilLeft: [UUID] = []
        // Taken out of the folder by the user: no longer managed.
        var release: [UUID] = []
    }

    static func plan(folderID: UUID, fils: [Fil], fetched: [GitHubPR], inUse: Set<UUID>) -> Plan {
        var plan = Plan()
        let managed = fils.filter { $0.sourceKey != nil && !$0.archived }
        let open = Dictionary(fetched.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var present = Set(fils.filter { !$0.archived }.compactMap { ($0.homeURL ?? $0.currentURL).flatMap { key(of: $0.absoluteString)?.absoluteString } })
        for fil in managed {
            guard fil.folderID == folderID else {
                plan.release.append(fil.id)
                continue
            }
            if let pr = open[fil.sourceKey!] {
                if !fil.renamed && fil.title != pr.title { plan.retitle[fil.id] = pr.title }
            } else if inUse.contains(fil.id) {
                plan.keepUntilLeft.append(fil.id)
            } else {
                plan.remove.append(fil.id)
            }
        }
        for pr in fetched where !present.contains(pr.key) {
            plan.add.append(pr)
            present.insert(pr.key)
        }
        return plan
    }
}

// Loads the lists off screen, in the data store of the folder's space, and reads them.
@MainActor
final class GitHubPRFetcher: NSObject, WKNavigationDelegate {
    enum Result: Equatable {
        case prs([GitHubPR])
        case signedOut
        case failed
    }

    private var webView: WKWebView?
    private var finished: CheckedContinuation<Bool, Never>?
    // A test copy reads a saved page instead of github.com.
    var override: URL?

    func fetch(scope: String, dataStore: WKWebsiteDataStore) async -> Result {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.applicationNameForUserAgent = "Version/\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0 Safari/605.1.15"
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        webView.navigationDelegate = self
        self.webView = webView
        defer {
            webView.stopLoading()
            self.webView = nil
        }
        var all: [GitHubPR] = []
        for url in override.map({ [$0] }) ?? GitHubPRs.queries(scope: scope) {
            guard await load(url, in: webView) else { return .failed }
            guard var page = await read(webView) else { return .failed }
            if GitHubPRs.isSignedOut(finalURL: webView.url, login: page.login) { return .signedOut }
            // The list may still be drawing when the load ends.
            for _ in 0..<settleChecks where page.prs.isEmpty {
                try? await Task.sleep(for: .milliseconds(500))
                guard let again = await read(webView) else { return .failed }
                page = again
            }
            all += page.prs.filter { pr in !all.contains { $0.key == pr.key } }
        }
        return .prs(all)
    }

    var settleChecks = 8

    private func read(_ webView: WKWebView) async -> (login: String, prs: [GitHubPR])? {
        guard let page = try? await webView.evaluateJavaScript(GitHubPRs.readPage) as? [String: Any],
              let links = page["links"] as? [[String]] else { return nil }
        return (page["login"] as? String ?? "", GitHubPRs.prs(from: links))
    }

    private func load(_ url: URL, in webView: WKWebView) async -> Bool {
        await withCheckedContinuation { continuation in
            finished = continuation
            if url.isFileURL { webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) } else { webView.load(URLRequest(url: url)) }
            Task {
                try? await Task.sleep(for: .seconds(30))
                self.finish(false)
            }
        }
    }

    private func finish(_ ok: Bool) {
        finished?.resume(returning: ok)
        finished = nil
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { finish(true) }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { finish(false) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { finish(false) }
    }
}

struct LiveFolderStatus: Equatable {
    var lastSync: Date?
    var signedOut = false
    var failed = false
}

extension Store {
    func feedWithPRs(_ folderID: UUID, scope: String) {
        guard let i = folders.firstIndex(where: { $0.id == folderID }) else { return }
        let scope = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        folders[i].source = scope.isEmpty ? nil : .githubPRs(scope: scope)
        save()
        Task { await refreshLiveFolder(folderID) }
    }

    // The rows stay as plain pins.
    func stopFeeding(_ folderID: UUID) {
        guard let i = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[i].source = nil
        for f in fils.indices where fils[f].folderID == folderID { fils[f].sourceKey = nil }
        library.liveFolders[folderID] = nil
        save()
    }

    func refreshLiveFolder(_ folderID: UUID) async {
        guard !isPrivate, isOnline, !library.syncingFolders.contains(folderID),
              let folder = folders.first(where: { $0.id == folderID }), case .githubPRs(let scope) = folder.source else { return }
        library.syncingFolders.insert(folderID)
        defer { library.syncingFolders.remove(folderID) }
        let profile = spaces.first { $0.id == folder.spaceID }?.profileID
        let result = await library.prFetcher.fetch(scope: scope, dataStore: configuration(for: profile).websiteDataStore)
        // Deleted or fed otherwise while the lists loaded: nothing to fill.
        guard folders.first(where: { $0.id == folderID })?.source == folder.source else { return }
        var status = library.liveFolders[folderID] ?? LiveFolderStatus()
        switch result {
        case .prs(let prs):
            apply(GitHubPRs.plan(folderID: folderID, fils: fils, fetched: prs, inUse: inUse), to: folder)
            status = LiveFolderStatus(lastSync: .now)
        case .signedOut:
            status.signedOut = true
            status.failed = false
        case .failed:
            status.failed = true
        }
        library.liveFolders[folderID] = status
    }

    func refreshLiveFolderIfStale(_ folderID: UUID) {
        let last = library.liveFolders[folderID]?.lastSync ?? .distantPast
        guard Date.now.timeIntervalSince(last) > GitHubPRs.refreshOnOpenAfter else { return }
        Task { await refreshLiveFolder(folderID) }
    }

    // On screen in a window: a closed pull request waits for the user to leave it.
    private var inUse: Set<UUID> { onScreen }

    func apply(_ plan: GitHubPRs.Plan, to folder: Folder) {
        for f in fils.indices {
            if let title = plan.retitle[fils[f].id] { fils[f].title = title }
            if plan.release.contains(fils[f].id) { fils[f].sourceKey = nil }
        }
        for pr in plan.add {
            var fil = Fil(title: pr.title, currentURL: pr.url, kind: .pin, spaceID: folder.spaceID, folderID: folder.id, homeURL: pr.url)
            fil.sourceKey = pr.key
            fils.append(fil)
        }
        library.closedPRs.formUnion(plan.keepUntilLeft)
        plan.remove.forEach(delete)
        save()
    }

    // Closed pull requests the user has now left go.
    func pruneClosedPRs() {
        let gone = library.closedPRs.subtracting(inUse)
        guard !gone.isEmpty else { return }
        library.closedPRs.subtract(gone)
        gone.forEach(delete)
    }

    func startLiveFolders() {
        Task { [weak library] in
            try? await Task.sleep(for: .seconds(10))
            while let library {
                var failed = false
                for folder in library.folders where folder.source != nil {
                    guard let window = library.frontWindow else { break }
                    await window.refreshLiveFolder(folder.id)
                    failed = failed || library.liveFolders[folder.id]?.failed == true
                }
                try? await Task.sleep(for: failed ? GitHubPRs.retryAfterFailure : GitHubPRs.refreshEvery)
            }
        }
    }
}
