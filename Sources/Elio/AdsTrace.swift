import Foundation
import WebKit

// Started with ELIO_ADS_TRACE=1, Elio writes what TF1's player loads and what fails to tf1-ads.log.
final class AdsTrace: NSObject, WKScriptMessageHandler {
    static let name = "elioAdsTrace"
    static let enabled = ProcessInfo.processInfo.environment["ELIO_ADS_TRACE"] == "1"
    static let file = URL.libraryDirectory.appending(path: "Logs/\(AppFolder.url.lastPathComponent)/tf1-ads.log").path
    private let log = YouTubeTrace(file: file)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.securityOrigin.host.hasSuffix("tf1.fr"), let line = message.body as? String else { return }
        log.write(line)
    }

    static let script = #"""
    (() => {
      if (!/(^|\.)tf1\.fr$/.test(location.hostname)) return;
      const say = (kind, data) => { try { webkit.messageHandlers.elioAdsTrace.postMessage(location.hostname + ' ' + kind + ' ' + JSON.stringify(data)); } catch {} };
      const cut = url => String(url).slice(0, 300);
      const fetch = window.fetch;
      window.fetch = function (input) {
        const url = cut(input && input.url || input);
        return fetch.apply(this, arguments).then(
          response => { say('fetch', { url, status: response.status }); return response; },
          error => { say('fetch-failed', { url, error: String(error) }); throw error; });
      };
      const open = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (method, url) {
        const target = cut(url);
        this.addEventListener('loadend', () => say(this.status ? 'xhr' : 'xhr-failed', { url: target, status: this.status }));
        return open.apply(this, arguments);
      };
      for (const type of ['loadstart', 'error', 'playing', 'ended', 'abort'])
        document.addEventListener(type, event => {
          const media = event.target;
          if (media instanceof HTMLMediaElement) say('media-' + type, { src: cut(media.currentSrc || media.src), error: media.error && media.error.code });
        }, true);
      let walled = false;
      setInterval(() => {
        if (!walled && document.body && /bloqueur de publicit/i.test(document.body.innerText)) { walled = true; say('wall', {}); }
        if (document.body && /toujours l[àa]\s*\?/i.test(document.body.innerText)) say('still-there', {});
      }, 1000);
      say('page', { url: cut(location.href) });
    })();
    """#
}
