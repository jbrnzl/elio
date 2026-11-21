import AppKit
import Foundation
import Testing
import WebKit
@testable import Elio

// Watches a real player's videos without ever entering picture in picture. The page is muted and its window never shown.
// Run with ELIO_PIP_PROBE=1 [ELIO_PIP_PROBE_URL=…] [ELIO_PIP_PROBE_SECONDS=…] [ELIO_PIP_PROBE_OUT=<file>] swift test --filter PiPSiteProbe
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ELIO_PIP_PROBE"] == "1"))
struct PiPSiteProbe {
    final class Log: NSObject, WKScriptMessageHandler {
        var lines: [String] = []
        let start = Date()
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let line = String(format: "%6.1f ", Date().timeIntervalSince(start)) + "\(message.body)"
            lines.append(line)
            print(line)
        }
    }

    static let spy = """
    (() => {
      window.__probeUnmute = __UNMUTE__;
      const log = (m) => { try { webkit.messageHandlers.probe.postMessage(location.host + ' ' + m); } catch (e) {} };
      const name = (v) => v ? (v.__probeId ||= 'v' + Math.random().toString(36).slice(2, 6)) : '-';
      const P = HTMLMediaElement.prototype, V = HTMLVideoElement.prototype;
      const wrap = (proto, key) => {
        const f = proto[key]; if (!f) return;
        proto[key] = function (...a) { log(key + ' ' + name(this) + ' ' + JSON.stringify(a).slice(0, 80) + ' mode=' + this.webkitPresentationMode); return f.apply(this, a); };
      };
      ['webkitSetPresentationMode', 'requestPictureInPicture'].forEach(k => wrap(V, k));
      ['play', 'pause', 'load'].forEach(k => wrap(P, k));
      const dx = Object.getOwnPropertyDescriptor(Document.prototype, 'exitPictureInPicture');
      if (dx) Document.prototype.exitPictureInPicture = function () { log('exitPictureInPicture'); return dx.value.apply(this); };
      const d = Object.getOwnPropertyDescriptor(V, 'disablePictureInPicture');
      if (d) Object.defineProperty(V, 'disablePictureInPicture', { configurable: true, get() { return d.get.call(this); },
        set(x) { log('disablePictureInPicture= ' + x + ' ' + name(this) + ' mode=' + this.webkitPresentationMode); d.set.call(this, x); } });
      const src = Object.getOwnPropertyDescriptor(P, 'src');
      Object.defineProperty(P, 'src', { configurable: true, get() { return src.get.call(this); },
        set(x) { log('src= ' + name(this) + ' ' + String(x).slice(0, 90)); src.set.call(this, x); } });
      const add = EventTarget.prototype.addEventListener;
      EventTarget.prototype.addEventListener = function (t, ...r) {
        if (/pictureinpicture|presentationmode|visibilitychange/.test(t)) log('listen ' + t + ' on ' + (this.tagName || this.constructor.name) + ' ' + (this.tagName === 'VIDEO' ? name(this) : ''));
        return add.call(this, t, ...r);
      };
      for (const e of ['enterpictureinpicture', 'leavepictureinpicture', 'webkitpresentationmodechanged', 'emptied', 'loadstart', 'ended', 'playing', 'pause'])
        add.call(document, e, (ev) => log('event ' + e + ' ' + name(ev.target) + ' mode=' + ev.target.webkitPresentationMode), true);
      const all = (root, out = []) => {
        for (const el of root.querySelectorAll('*')) {
          if (el.tagName === 'VIDEO') out.push(el);
          if (el.shadowRoot) all(el.shadowRoot, out);
        }
        return out;
      };
      let last = '';
      setInterval(() => {
        const s = all(document).map(v => {
          const r = v.getBoundingClientRect();
          return [name(v), v.isConnected ? 'in' : 'out', v.getRootNode() === document ? 'doc' : 'shadow', Math.round(r.width) + 'x' + Math.round(r.height),
                  v.paused ? 'paused' : 'playing', v.muted ? 'muted' : 'sound', 'vol' + v.volume, 'rs' + v.readyState, v.disablePictureInPicture ? 'noPiP' : 'PiP',
                  v.webkitPresentationMode, (v.currentSrc || '').slice(0, 50), v.parentElement && (v.parentElement.id || v.parentElement.className).toString().slice(0, 40)].join(' ');
        }).join(' | ');
        if (s !== last) { last = s; log('videos(' + document.visibilityState + '): ' + (s || 'none')); }
        if (window.__probeUnmute) for (const v of all(document)) if (v.closest('.ntrs-media-container') && v.muted && !v.paused) { v.muted = false; v.volume = 1; log('unmuted ' + name(v)); }
      }, 1000);
      new MutationObserver(ms => { for (const m of ms) for (const n of m.removedNodes) if (n.tagName === 'VIDEO' || n.querySelector?.('video')) log('removed ' + (n.tagName === 'VIDEO' ? name(n) : n.tagName)); })
        .observe(document, { childList: true, subtree: true });
    })();
    """

    // Refuses everything a consent banner asks, when it offers that.
    static let refuse = """
    (() => {
      try { if (window.Didomi) { Didomi.setUserDisagreeToAll(); return 'didomi'; } } catch (e) {}
      const b = [...document.querySelectorAll('button, a')].find(b => /continuer sans accepter|tout refuser|refuser/i.test(b.textContent));
      if (b) { b.click(); return 'button'; }
      return 'none';
    })()
    """

    @Test func watchThePlayer() async throws {
        let env = ProcessInfo.processInfo.environment
        let url = URL(string: env["ELIO_PIP_PROBE_URL"] ?? "https://www.tf1info.fr/direct/")!
        let seconds = Double(env["ELIO_PIP_PROBE_SECONDS"] ?? "") ?? 120
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        PictureInPicture().install(in: configuration, store: nil)
        let log = Log()
        configuration.userContentController.add(log, name: "probe")
        configuration.userContentController.addUserScript(WKUserScript(source: Self.spy.replacingOccurrences(of: "__UNMUTE__", with: env["ELIO_PIP_PROBE_UNMUTE"] == "1" ? "true" : "false"), injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 860), configuration: configuration)
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        let mute = NSSelectorFromString("_setPageMuted:")
        try #require(webView.responds(to: mute))
        typealias Muter = @convention(c) (AnyObject, Selector, Int) -> Void
        unsafeBitCast(webView.method(for: mute), to: Muter.self)(webView, mute, 1)
        let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        webView.load(URLRequest(url: url))
        let end = Date().addingTimeInterval(seconds)
        var refused = false
        while Date() < end {
            try? await Task.sleep(for: .seconds(3))
            if !refused, let r = try? await webView.evaluateJavaScript(Self.refuse) as? String, r != "none" { refused = true; log.lines.append("consent refused: \(r)") }
        }
        if let out = env["ELIO_PIP_PROBE_OUT"] { try log.lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8) }
        _ = window
    }
}
