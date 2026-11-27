import Foundation
import WebKit

// WebKit keeps where a page was scrolled, except for another site's page in a web view woken from its interactionState:
// back lands at its top. Elio remembers each page's last scroll and puts it back when WebKit did not.
@MainActor
final class BackScroll: NSObject, WKScriptMessageHandler {
    static let shared = BackScroll()
    static let world = WKContentWorld.world(name: "elio-scroll")
    static let name = "elioScroll"
    static let limit = 200

    // Started with ELIO_BACK_TRACE=1, Elio writes each back and forward to back-forward.log.
    nonisolated static let trace = ProcessInfo.processInfo.environment["ELIO_BACK_TRACE"] == "1"
        ? URL.libraryDirectory.appending(path: "Logs/\(AppFolder.url.lastPathComponent)/back-forward.log") : nil
    nonisolated static let traceQueue = DispatchQueue(label: "elio.back-trace")

    private let sessions = NSMapTable<WKWebView, FilSession>.weakToWeakObjects()

    func install(in controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        controller.add(self, contentWorld: Self.world, name: Self.name)
    }

    func register(_ session: FilSession) {
        sessions.setObject(session, forKey: session.webView)
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let webView = message.webView, let session = sessions.object(forKey: webView),
                  let body = message.body as? [String: Any], let type = body["type"] as? String,
                  let url = body["url"] as? String, let y = body["y"] as? Double else { return }
            switch type {
            case "hide": session.left(url, at: y)
            case "show": session.arrived(url, at: y, fromCache: body["persisted"] as? Bool ?? false)
            default: break
            }
        }
    }

    nonisolated static func note(_ text: String) {
        guard let trace else { return }
        let line = ISO8601DateFormatter().string(from: .now) + " " + text + "\n"
        traceQueue.async {
            try? FileManager.default.createDirectory(at: trace.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: trace) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: trace)
            }
        }
    }

    static let script = """
    (() => {
      const post = (type, persisted) => {
        try { webkit.messageHandlers.elioScroll.postMessage({ type, persisted, url: location.href, y: scrollY }); } catch (e) {}
      };
      addEventListener('pagehide', (e) => post('hide', e.persisted));
      addEventListener('pageshow', (e) => post('show', e.persisted));
    })();
    """
}

extension FilSession {
    func goBack(via trigger: String) {
        backForwardTrigger = trigger
        webView.goBack()
    }

    func goForward(via trigger: String) {
        backForwardTrigger = trigger
        webView.goForward()
    }

    func left(_ url: String, at y: Double) {
        scrolls[url] = y
        if scrolls.count > BackScroll.limit, let first = scrolls.keys.first(where: { $0 != url }) { scrolls[first] = nil }
        if BackScroll.trace != nil { BackScroll.note("leave \(url) scrollY \(y)") }
    }

    func arrived(_ url: String, at y: Double, fromCache: Bool) {
        guard let trigger = arrivingBy else { return }
        arrivingBy = nil
        let saved = scrolls[url] ?? 0
        let restores = !fromCache && y < 1 && saved >= 1
        if BackScroll.trace != nil {
            BackScroll.note("\(trigger) to \(url): \(fromCache ? "back/forward cache" : "reloaded"), left at \(saved), arrived at \(y)"
                + (restores ? ", Elio scrolls back" : ""))
        }
        pendingScroll = (url, restores ? saved : nil)
        if !webView.isLoading { scrollBack() }
    }

    // WebKit puts its own saved position back when the load ends, after pageshow: Elio's goes in after it.
    func scrollBack() {
        guard let (url, y) = pendingScroll else { return }
        pendingScroll = nil
        guard webView.url?.absoluteString == url else { return }
        if let y { webView.evaluateJavaScript("scrollTo(scrollX, \(y))", in: nil, in: BackScroll.world) }
        guard BackScroll.trace != nil else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, webView.url?.absoluteString == url else { return }
            let settled = try? await webView.evaluateJavaScript("scrollY", in: nil, contentWorld: BackScroll.world)
            BackScroll.note("settled \(url) scrollY \(settled.map { "\($0)" } ?? "?")")
        }
    }
}
