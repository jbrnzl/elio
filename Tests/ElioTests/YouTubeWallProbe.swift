import AppKit
import Foundation
import Testing
import WebKit
@testable import Elio

// Opens real YouTube videos in a fresh, signed-out page and tells whether they play. The page is muted and its window never shown.
// Run with ELIO_YOUTUBE_PROBE=1 ELIO_YOUTUBE_PROBE_OUT=<folder> [ELIO_YOUTUBE_PROBE_VIDEOS=id,id] [ELIO_YOUTUBE_PROBE_RULES=<Filters folder>]
//   [ELIO_YOUTUBE_PROBE_COOKIES=<copy of a .binarycookies file>] [ELIO_YOUTUBE_PROBE_SCRIPT=0] [ELIO_YOUTUBE_PROBE_SHORTS=<count>] swift test --filter YouTubeWallProbe
// With ELIO_YOUTUBE_PROBE_SHORTS, each video is opened as a short (an empty id opens the Shorts feed) and that many next shorts follow.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ELIO_YOUTUBE_PROBE"] == "1"))
struct YouTubeWallProbe {
    static let state = """
    (() => {
      const player = document.getElementById('movie_player');
      const response = player && player.getPlayerResponse && player.getPlayerResponse();
      const video = document.querySelector('video.html5-main-video');
      const stats = player && player.getStatsForNerds ? player.getStatsForNerds() : {};
      const wall = Array.from(document.querySelectorAll('ytd-enforcement-message-view-model')).some((e) => !e.closest('[hidden]'));
      const playing = Array.from(document.querySelectorAll('video')).map((v) => [Math.round(v.currentTime * 10) / 10, v.readyState, v.paused ? 'paused' : 'playing', v.getBoundingClientRect().width > 0 ? 'shown' : 'hidden'].join(' '));
      return JSON.stringify({ muted: player && player.isMuted ? player.isMuted() : null, volume: player && player.getVolume ? player.getVolume() : null, elementMuted: video ? video.muted : null, mutedBy: window.probeMutes || 0, first: window.probeFirst || null, everMuted: window.probeEverMuted || null, kept: [sessionStorage, localStorage].map((s) => s.getItem('yt-player-volume')), path: location.pathname, videos: playing, status: response && response.playabilityStatus && response.playabilityStatus.status,
        time: video ? Math.round(video.currentTime * 10) / 10 : null, ready: video ? video.readyState : null, paused: video ? video.paused : null,
        resolution: stats.resolution, debug: String(stats.debug_info || '').slice(0, 60), wall });
    })()
    """

    @Test func watchVideos() async throws {
        let env = ProcessInfo.processInfo.environment
        let out = URL(filePath: try #require(env["ELIO_YOUTUBE_PROBE_OUT"]))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let videos = (env["ELIO_YOUTUBE_PROBE_VIDEOS"] ?? "xxYNd51Hm6w,jNQXAC9IVRw,dQw4w9WgXcQ").split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        var lists: [WKContentRuleList] = []
        if let rules = env["ELIO_YOUTUBE_PROBE_RULES"] {
            let store = WKContentRuleListStore(url: out.appending(path: "compiled"))!
            for file in try FileManager.default.contentsOfDirectory(at: URL(filePath: rules), includingPropertiesForKeys: nil)
            where file.pathExtension == "json" {
                let json = try String(contentsOf: file, encoding: .utf8)
                lists.append(try await store.compileContentRuleList(forIdentifier: file.deletingPathExtension().lastPathComponent, encodedContentRuleList: json)!)
            }
        }
        let store = WKWebsiteDataStore.nonPersistent()
        if let file = env["ELIO_YOUTUBE_PROBE_COOKIES"] {
            for cookie in try Self.cookies(in: Data(contentsOf: URL(filePath: file))) where cookie.domain.hasSuffix("youtube.com") || cookie.domain.hasSuffix("google.com") {
                await store.httpCookieStore.setCookie(cookie)
            }
        }
        var summary: [String] = ["rules: \(lists.count) lists, script: \(env["ELIO_YOUTUBE_PROBE_SCRIPT"] != "0")"]
        for id in videos {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = store
            switch env["ELIO_YOUTUBE_PROBE_AUTOPLAY"] {
            case "default": break
            case "gesture": configuration.mediaTypesRequiringUserActionForPlayback = .all
            default: configuration.mediaTypesRequiringUserActionForPlayback = []
            }
            configuration.applicationNameForUserAgent = "Version/\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0 Safari/605.1.15"
            lists.forEach(configuration.userContentController.add)
            let trace = YouTubeTrace(file: out.appending(path: "\(id).trace").path)
            configuration.userContentController.add(trace, contentWorld: .page, name: YouTubeTrace.name)
            if let memory = env["ELIO_YOUTUBE_PROBE_MEMORY"] {
                configuration.userContentController.addUserScript(WKUserScript(
                    source: "try { if (location.hostname.endsWith('youtube.com') && !localStorage.getItem('elio-youtube-shape')) localStorage.setItem('elio-youtube-shape', '\(memory)'); } catch (e) {}",
                    injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
            }
            configuration.userContentController.addUserScript(WKUserScript(source: """
                setInterval(() => {
                  const player = document.getElementById('movie_player');
                  if (!player || !player.isMuted || !player.getPlayerState) return;
                  const muted = player.isMuted(), auto = player.isMutedByMutedAutoplay ? player.isMutedByMutedAutoplay() : null;
                  if (muted) window.probeEverMuted = { auto, state: player.getPlayerState(), at: Math.round(performance.now()) };
                  if (!window.probeFirst && player.getPlayerState() === 1) window.probeFirst = { muted, auto };
                }, 20);
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
            configuration.userContentController.addUserScript(WKUserScript(source: """
                window.probeMutes2 = [];
                const parse = JSON.parse;
                const walk = (value, path, depth) => {
                  if (!value || typeof value !== 'object' || depth > 12) return;
                  for (const key of Object.keys(value)) {
                    if (/mute|inline|autoplay/i.test(key)) window.probeMutes2.push(path + '.' + key + '=' + String(JSON.stringify(value[key])).slice(0, 80));
                    walk(value[key], path + '.' + key, depth + 1);
                  }
                };
                JSON.parse = function (text) {
                  const value = parse.apply(this, arguments);
                  try { if (typeof text === 'string' && text.includes('playabilityStatus') && window.probeMutes2.length < 400) { window.probeMutes2.push('---'); walk(value, '', 0); } } catch (e) {}
                  return value;
                };
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
            // ELIO_YOUTUBE_PROBE_MUTED=1: the player mutes itself on each video asked again, as reported in Elio Bêta.
            if env["ELIO_YOUTUBE_PROBE_MUTED"] == "1" {
                configuration.userContentController.addUserScript(WKUserScript(source: """
                    let muted = null;
                    const mute = (player) => {
                      const kept = [sessionStorage, localStorage].map((store) => store.getItem('yt-player-volume'));
                      player.mute();
                      window.probeMutes = (window.probeMutes || 0) + 1;
                      [sessionStorage, localStorage].forEach((store, i) => kept[i] === null ? store.removeItem('yt-player-volume') : store.setItem('yt-player-volume', kept[i]));
                    };
                    setInterval(() => {
                      const player = document.getElementById('movie_player');
                      const id = new URLSearchParams(location.search).get('v');
                      if (!player || !player.getPlayerState || player.getPlayerState() !== 1 || muted === id) return;
                      muted = id;
                      mute(player);
                      setTimeout(() => mute(player), 1500);
                    }, 50);
                    """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
            }
            if env["ELIO_YOUTUBE_PROBE_SCRIPT"] != "0" {
                configuration.userContentController.addUserScript(
                    WKUserScript(source: (env["ELIO_YOUTUBE_PROBE_PARAMS"] ?? "").split(separator: ";").reduce(ContentBlocker.youTubeScript) { source, swap in
                        let pair = swap.split(separator: "=", maxSplits: 1).map(String.init)
                        return source.replacingOccurrences(of: "'\(pair[0])'", with: "'\(pair[1])'")
                    }, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
            }
            let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 860), configuration: configuration)
            let mute = NSSelectorFromString("_setPageMuted:")
            typealias Muter = @convention(c) (AnyObject, Selector, Int) -> Void
            if webView.responds(to: mute) { unsafeBitCast(webView.method(for: mute), to: Muter.self)(webView, mute, 1) }
            let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = webView
            if env["ELIO_YOUTUBE_PROBE_BODIES"] == "1" {
                configuration.userContentController.addUserScript(WKUserScript(source: """
                  const f = window.fetch;
                  window.fetch = function (input, init) {
                    const url = typeof input === 'string' ? input : input && input.url;
                    if (/youtubei\\/v1\\/(player|get_watch)/.test(url || '')) {
                      const body = init && init.body;
                      webkit.messageHandlers.elioYouTube.postMessage(JSON.stringify({ body: url.split('?')[0].slice(-20), type: typeof body, input: typeof input, text: typeof body === 'string' ? body.slice(0, 400) : String(body) }));
                    }
                    return f.apply(this, arguments);
                  };
                  const st = JSON.stringify;
                  JSON.stringify = function (value) {
                    if (value && typeof value === 'object' && (value.playerRequest || value.watchNextRequest)) {
                      const inner = value.playerRequest || {};
                      webkit.messageHandlers.elioYouTube.postMessage(st({ outer: Object.keys(value).join(), inner: Object.keys(inner).join(), playback: Object.keys(inner.playbackContext || {}).join() }));
                    }
                    return st.apply(this, arguments);
                  };
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
            }
            let shorts = Int(env["ELIO_YOUTUBE_PROBE_SHORTS"] ?? "")
            let from = env["ELIO_YOUTUBE_PROBE_FROM"]
            webView.load(URLRequest(url: URL(string: from ?? (shorts == nil ? "https://www.youtube.com/watch?v=\(id)" : "https://www.youtube.com/shorts/\(id)"))!))
            var states: [String] = []
            let opened = Date()
            var played: Double?
            if let click = env["ELIO_YOUTUBE_PROBE_CLICK"] {
                try? await Task.sleep(for: .seconds(8))
                let link = try? await webView.evaluateJavaScript("(() => { const a = Array.from(document.querySelectorAll('a[href^=\"\(click)\"]')).find((a) => !a.href.includes('\(id)')); a?.click(); return a ? a.getAttribute('href') : 'none'; })()")
                states.append("CLICK \(link ?? "?")")
            }
            for _ in 0..<(env["ELIO_YOUTUBE_PROBE_TIMING"] == "1" ? 60 : 0) {
                try? await Task.sleep(for: .milliseconds(500))
                let line = (try? await webView.evaluateJavaScript(Self.state) as? String) ?? "?"
                if played == nil, let data = line.data(using: .utf8), let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let time = state["time"] as? Double, time >= 1, state["paused"] as? Bool == false {
                    played = Date().timeIntervalSince(opened) - time
                }
                if let played, Date().timeIntervalSince(opened) > played + 12 { break }
            }
            if env["ELIO_YOUTUBE_PROBE_TIMING"] == "1" {
                let asks = ((try? String(contentsOf: out.appending(path: "\(id).trace"), encoding: .utf8)) ?? "").components(separatedBy: #""ask""#).count - 1
                let stalls = (try? await webView.evaluateJavaScript("document.querySelectorAll('yt-notification-action-renderer, tp-yt-paper-toast').length") as? Int) ?? -1
                states.append("first frame after \(played.map { String(format: "%.1f s", $0) } ?? "never"), asks \(asks), toasts \(stalls)")
                states.append((try? await webView.evaluateJavaScript(Self.state) as? String) ?? "?")
                let keys = (try? await webView.evaluateJavaScript("window.probeMutes2.join('\\n')") as? String) ?? ""
                try? keys.write(to: out.appending(path: "\(id).keys"), atomically: true, encoding: .utf8)
            }
            for step in 0..<(env["ELIO_YOUTUBE_PROBE_TIMING"] == "1" ? 0 : shorts.map { ($0 + 1) * 4 + 1 } ?? 12) {
                if from != nil, step == 1 {
                    let link = try? await webView.evaluateJavaScript("(() => { const a = document.querySelector('a[href^=\"/shorts/\"]'); a?.click(); return a ? a.getAttribute('href') : 'none'; })()")
                    states.append("CLICK \(link ?? "?")")
                }
                if let shorts, step > 1, step % 4 == 1, step / 4 <= shorts {
                    let next = try? await webView.evaluateJavaScript("(() => { const b = document.querySelector('#navigation-button-down button'); b?.click(); return b ? 'button' : Array.from(document.querySelectorAll('button[aria-label]'), (e) => e.getAttribute('aria-label')).join(';').slice(0, 300); })()")
                    states.append("NEXT \(next ?? "?")")
                }
                try? await Task.sleep(for: .seconds(3))
                _ = try? await webView.evaluateJavaScript("Array.from(document.querySelectorAll('ytd-consent-bump-v2-lightbox button, form button')).find((b) => /tout refuser|reject all/i.test(b.textContent))?.click()")
                if shorts == nil { _ = try? await webView.evaluateJavaScript("document.querySelector('video')?.play()") }
                states.append((try? await webView.evaluateJavaScript(Self.state) as? String) ?? "?")
            }
            if let image = try? await webView.takeSnapshot(configuration: nil), let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try png.write(to: out.appending(path: "\(id).png"))
            }
            summary.append("\(id): " + states.joined(separator: " | "))
            window.close()
        }
        try summary.joined(separator: "\n").write(to: out.appending(path: "summary.txt"), atomically: true, encoding: .utf8)
        print(summary.joined(separator: "\n"))
    }

    // Safari's cookie file: pages of cookies, each with its fields at offsets from its start.
    static func cookies(in data: Data) throws -> [HTTPCookie] {
        let bytes = [UInt8](data)
        func big(_ at: Int) -> Int { bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
        func little(_ at: Int) -> Int { bytes[at..<at + 4].reversed().reduce(0) { $0 << 8 | Int($1) } }
        func text(_ at: Int) -> String { String(decoding: bytes[at...].prefix { $0 != 0 }, as: UTF8.self) }
        guard bytes.count > 8, String(decoding: bytes[0..<4], as: UTF8.self) == "cook" else { return [] }
        let pages = big(4)
        var page = 8 + pages * 4
        var found: [HTTPCookie] = []
        for index in 0..<pages {
            let size = big(8 + index * 4)
            let count = little(page + 4)
            for slot in 0..<count {
                let start = page + little(page + 8 + slot * 4)
                let flags = little(start + 8)
                let expiry = bytes[start + 40..<start + 48].withUnsafeBytes { $0.loadUnaligned(as: Double.self) }
                var properties: [HTTPCookiePropertyKey: Any] = [
                    .domain: text(start + little(start + 16)), .name: text(start + little(start + 20)),
                    .path: text(start + little(start + 24)), .value: text(start + little(start + 28)),
                    .expires: Date(timeIntervalSinceReferenceDate: expiry),
                ]
                if flags & 1 != 0 { properties[.secure] = "TRUE" }
                if let cookie = HTTPCookie(properties: properties) { found.append(cookie) }
            }
            page += size
        }
        return found
    }
}
