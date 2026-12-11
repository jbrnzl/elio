import AppKit
import Darwin
import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
final class PageLoad: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Never>?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { continuation?.resume(); continuation = nil }
    func wait() async { await withCheckedContinuation { continuation = $0 } }
}

// Muted videos fed by canvas streams: no file, no audio track, and no window is ever shown.
@MainActor
struct PictureInPictureTests {
    private static let page = """
    <!doctype html><body style="margin:0">
    <video id="small" muted playsinline width="200" height="120"></video>
    <video id="large" muted playsinline width="640" height="360"></video>
    <video id="opted-out" muted playsinline width="900" height="500" disablepictureinpicture></video>
    <video id="tiny" muted playsinline width="40" height="30"></video>
    <iframe id="frame" width="400" height="260" srcdoc="<video id='inner' muted playsinline width='320' height='180'></video>"></iframe>
    <script>
    function feed(v) {
      const c = document.createElement('canvas'); c.width = 64; c.height = 36;
      const g = c.getContext('2d');
      setInterval(() => { g.fillStyle = '#' + Math.floor(Math.random() * 4096).toString(16).padStart(3, '0'); g.fillRect(0, 0, 64, 36); }, 50);
      v.srcObject = c.captureStream(20);
    }
    for (const v of document.querySelectorAll('video')) feed(v);
    document.getElementById('frame').onload = () => { const inner = document.getElementById('frame').contentDocument.getElementById('inner'); feed(inner); inner.play(); };
    </script>
    """

    private func makeWebView(_ pip: PictureInPicture?) -> (WKWebView, NSWindow) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        pip?.install(in: configuration, store: nil)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        return (webView, window)
    }

    private func load(_ webView: WKWebView, html: String = Self.page) async {
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString(html, baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        _ = try? await webView.evaluateJavaScript("Promise.all([...document.querySelectorAll('video')].map(v => v.play())).then(() => 1)")
        try? await Task.sleep(for: .milliseconds(600))
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<40 where !done() { try? await Task.sleep(for: .milliseconds(100)) }
    }

    @Test func thePreferenceUnlocksPictureInPicture() async throws {
        #expect(PictureInPicture.isSupported)
        let check = "document.getElementById('large').webkitSupportsPresentationMode('picture-in-picture')"
        let (plain, w1) = makeWebView(nil)
        await load(plain)
        #expect(try await plain.evaluateJavaScript(check) as? Bool == false)
        let (enabled, w2) = makeWebView(PictureInPicture())
        await load(enabled)
        #expect(try await enabled.evaluateJavaScript(check) as? Bool == true)
        _ = (w1, w2)
    }

    @Test func picksTheLargestPlayingVideoAndReportsEveryFrame() async throws {
        let pip = PictureInPicture()
        let (webView, window) = makeWebView(pip)
        await load(webView)
        await settle { (pip.frames[ObjectIdentifier(webView)]?.count ?? 0) >= 2 }
        let best = try await webView.evaluateJavaScript("elioPiPBest()", in: nil, contentWorld: PictureInPicture.world) as? String
        #expect(best == "large")
        let frames = try #require(pip.frames[ObjectIdentifier(webView)])
        #expect(frames.count == 2)
        let allPlaying = frames.values.allSatisfy { $0.playing }
        #expect(allPlaying)
        #expect(pip.isPlaying(webView) && pip.hasVideo(webView) && !pip.isActive(webView))
        let main = frames.values.filter { $0.info.isMainFrame }.map(\.score)
        let inner = frames.values.filter { !$0.info.isMainFrame }.map(\.score)
        #expect(main.count == 1 && inner.count == 1)
        #expect((main.first ?? 0) > (inner.first ?? 0))
        _ = window
    }

    @Test func pausedVideosAreReported() async throws {
        let pip = PictureInPicture()
        let (webView, window) = makeWebView(pip)
        await load(webView)
        await settle { pip.isPlaying(webView) }
        _ = try await webView.evaluateJavaScript("document.querySelectorAll('video').forEach(v => v.pause()); document.getElementById('frame').contentDocument.getElementById('inner').pause(); 1")
        await settle { !pip.isPlaying(webView) }
        #expect(!pip.isPlaying(webView))
        #expect(pip.hasVideo(webView))
        _ = window
    }

    @Test func elioRunsWithAUserGestureInEveryFrame() async throws {
        let pip = PictureInPicture()
        let (webView, window) = makeWebView(pip)
        await load(webView)
        await settle { (pip.frames[ObjectIdentifier(webView)]?.count ?? 0) >= 2 }
        for frame in try #require(pip.frames[ObjectIdentifier(webView)]).values {
            let active = try await webView.evaluateJavaScript("navigator.userActivation.isActive", in: frame.info, contentWorld: PictureInPicture.world)
            #expect(active as? Bool == true)
        }
        _ = window
    }

    final class Players: NSObject, WKURLSchemeHandler {
        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            let url = task.request.url!
            let html = url.host() == "player" ? """
                <!doctype html><video id=inner muted playsinline width=320 height=180></video><script>
                const c = document.createElement('canvas'); c.width = 64; c.height = 36; const g = c.getContext('2d');
                setInterval(() => { g.fillStyle = '#' + Math.floor(Math.random() * 4096).toString(16).padStart(3, '0'); g.fillRect(0, 0, 64, 36); }, 50);
                inner.srcObject = c.captureStream(20); inner.play();
                </script>
                """ : "<!doctype html><body style='margin:0'><iframe id=frame width=400 height=260 src='elio-test://player/1'></iframe>"
            task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: html.utf8.count, textEncodingName: "utf-8"))
            task.didReceive(Data(html.utf8))
            task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
    }

    @Test func aPlayerFromAnotherSiteReplacedByAnotherIsForgotten() async throws {
        let pip = PictureInPicture()
        let players = Players()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.setURLSchemeHandler(players, forURLScheme: "elio-test")
        pip.install(in: configuration, store: nil)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.load(URLRequest(url: URL(string: "elio-test://site/")!))
        await delegate.wait()
        await settle { (pip.frames[ObjectIdentifier(webView)]?.values.contains { !$0.info.isMainFrame && $0.playing }) == true }
        _ = try await webView.evaluateJavaScript("""
            frame.remove();
            const next = document.createElement('iframe'); next.width = 400; next.height = 260; next.src = 'elio-test://player/2';
            document.body.appendChild(next); 1
            """)
        try await Task.sleep(for: .seconds(2))
        let inner = (pip.frames[ObjectIdentifier(webView)] ?? [:]).values.filter { !$0.info.isMainFrame }
        #expect(inner.count == 1)
        _ = window
    }

    @Test func releasingForgetsThePage() async throws {
        let pip = PictureInPicture()
        let (webView, window) = makeWebView(pip)
        await load(webView)
        await settle { pip.hasVideo(webView) }
        pip.release(webView)
        #expect(!pip.hasVideo(webView) && !pip.isActive(webView))
        _ = window
    }

    @Test func automaticPictureInPicture() {
        typealias P = PictureInPicture
        #expect(P.autoAction(enabled: true, sound: true, mutedFil: false, inPiP: false, automatic: false, shown: false) == .enter)
        #expect(P.autoAction(enabled: false, sound: true, mutedFil: false, inPiP: false, automatic: false, shown: false) == .none)
        #expect(P.autoAction(enabled: true, sound: false, mutedFil: false, inPiP: false, automatic: false, shown: false) == .none)
        #expect(P.autoAction(enabled: true, sound: false, mutedFil: true, inPiP: false, automatic: false, shown: false) == .enter)
        #expect(P.autoAction(enabled: false, sound: false, mutedFil: true, inPiP: false, automatic: false, shown: false) == .none)
        #expect(P.autoAction(enabled: true, sound: true, mutedFil: false, inPiP: true, automatic: false, shown: false) == .none)
        #expect(P.autoAction(enabled: true, sound: true, mutedFil: false, inPiP: true, automatic: true, shown: true) == .exit)
        #expect(P.autoAction(enabled: true, sound: false, mutedFil: false, inPiP: true, automatic: true, shown: true) == .exit)
        #expect(P.autoAction(enabled: true, sound: true, mutedFil: false, inPiP: true, automatic: false, shown: true) == .none)
    }

    @Test func mutedVideosPlayWithoutSound() async throws {
        let pip = PictureInPicture()
        let (webView, window) = makeWebView(pip)
        await load(webView)
        await settle { pip.isPlaying(webView) }
        #expect(pip.isPlaying(webView) && !pip.playsSound(webView))
        _ = window
    }

    private static func fixture(_ name: String) -> String {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/\(name)")
        return "data:video/mp4;base64," + ((try? Data(contentsOf: url))?.base64EncodedString() ?? "")
    }

    // Both videos are unmuted and silent; only one has a sound track.
    @Test func onlyAVideoWithASoundTrackPlaysWithSound() async throws {
        let pip = PictureInPicture()
        let (webView, window) = makeWebView(pip)
        await load(webView, html: """
        <!doctype html><body style="margin:0">
        <video id="trackless" loop playsinline width="640" height="360" src="\(Self.fixture("silent-video.mp4"))"></video>
        <video id="track" loop playsinline width="320" height="180" src="\(Self.fixture("silent-video-audio.mp4"))"></video>
        """)
        await settle { pip.playsSound(webView) }
        #expect(pip.isPlaying(webView) && pip.playsSound(webView))
        let best = { (sound: Bool) in
            try await webView.evaluateJavaScript("elioPiPBest(\(sound))", in: nil, contentWorld: PictureInPicture.world) as? String
        }
        #expect(try await best(true) == "track")
        #expect(try await best(false) == "trackless")
        _ = try await webView.evaluateJavaScript("document.getElementById('track').volume = 0; 1")
        await settle { !pip.playsSound(webView) }
        #expect(!pip.playsSound(webView))
        _ = try await webView.evaluateJavaScript("const t = document.getElementById('track'); t.volume = 1; t.muted = true; 1")
        try? await Task.sleep(for: .milliseconds(400))
        #expect(!pip.playsSound(webView) && pip.isPlaying(webView))
        _ = window
    }

    private func storeWithFilInOtherSpace() -> (Store, Fil, Space) {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let here = Space(name: "Perso"), there = Space(name: "Travail")
        let current = Fil(title: "Ici", spaceID: here.id)
        let video = Fil(title: "Vidéo", spaceID: there.id)
        store.spaces = [here, there]
        store.fils = [current, video]
        store.activeSpaceID = here.id
        store.activeID = current.id
        return (store, video, there)
    }

    private func pipFor(_ store: Store, _ fil: Fil, raised: ((NSWindow?) -> Void)? = nil) -> (PictureInPicture, WKWebView, NSWindow, () -> Int) {
        let pip = PictureInPicture()
        pip.buttonDown = { false }
        let (webView, window) = makeWebView(pip)
        store.library.register(store)
        pip.libraries.add(store.library)
        var forward = 0
        pip.bringForward = { forward += 1; raised?($0) }
        let configuration = webView.configuration
        let session = FilSession(filID: fil.id, configuration: configuration)
        session.webView.frame = webView.frame
        window.contentView = session.webView
        store.sessions[fil.id] = session
        return (pip, session.webView, window, { forward })
    }

    @Test func returningToThePageSelectsTheFilInItsSpace() {
        let (store, video, there) = storeWithFilInOtherSpace()
        var raised: NSWindow?
        let (pip, webView, window, forward) = pipFor(store, video) { raised = $0 }
        store.window = window
        pip.returnToPage(of: webView)
        #expect(store.activeID == video.id)
        #expect(store.activeSpaceID == there.id)
        #expect(forward() == 1)
        #expect(raised === window)
        _ = window
    }

    @Test func webKitsRestoreRequestReachesElio() async throws {
        let (store, video, there) = storeWithFilInOtherSpace()
        let (pip, webView, window, forward) = pipFor(store, video)
        let session = try #require(store.sessions[video.id])
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        _ = try await webView.evaluateJavaScript("document.getElementById('large').play(); 1")
        try? await Task.sleep(for: .milliseconds(400))
        let restore = NSSelectorFromString("_webViewFullscreenMayReturnToInline:")
        #expect(session.responds(to: restore))
        pip.mayReturnToInline(webView)
        await settle { store.activeID == video.id }
        #expect(store.activeID == video.id && store.activeSpaceID == there.id)
        #expect(forward() == 1)
        _ = window
    }

    private static let pauseAll = "document.querySelectorAll('video').forEach(v => v.pause()); document.getElementById('frame').contentDocument.getElementById('inner').pause(); 1"

    // A player's iframe holds the floating video; the main frame has none.
    @Test func backToThePageAsksTheFrameTheVideoFloatsIn() async throws {
        let (store, video, there) = storeWithFilInOtherSpace()
        let (pip, webView, window, forward) = pipFor(store, video)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString("""
        <!doctype html><body style="margin:0">
        <iframe id="player" width="700" height="420" srcdoc="<video id='v' muted playsinline width='640' height='360'></video><script>const c=document.createElement('canvas');c.width=64;c.height=36;const g=c.getContext('2d');setInterval(()=>{g.fillRect(0,0,64,36)},50);const v=document.getElementById('v');v.srcObject=c.captureStream(20);v.play();</script>"></iframe>
        """, baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        await settle { pip.isPlaying(webView) }
        let inner = try #require(pip.frames[ObjectIdentifier(webView)]?.values.first { !$0.info.isMainFrame })
        _ = try await webView.evaluateJavaScript("""
            (() => { const v = document.getElementById('v'); Object.defineProperty(v, 'webkitPresentationMode', { get: () => 'picture-in-picture' });
              document.dispatchEvent(new Event('webkitpresentationmodechanged')); return 1; })()
            """, in: inner.info, contentWorld: PictureInPicture.world)
        await settle { pip.isActive(webView) }
        pip.mayReturnToInline(webView)
        await settle { store.activeID == video.id }
        #expect(store.activeID == video.id && store.activeSpaceID == there.id)
        #expect(forward() == 1)
        _ = window
    }

    // Clicking « back to the page » twice quickly is also a double click on PIPAgent's window.
    @Test func aDoubleClickWhileWebKitBringsTheVideoBackLeavesItToWebKit() async throws {
        let (store, video, _) = storeWithFilInOtherSpace()
        let (pip, webView, window, forward) = pipFor(store, video)
        await load(webView)
        try await fakePiP(webView, mode: "picture-in-picture")
        await settle { pip.isActive(webView) }
        var settled: [@MainActor () -> Void] = []
        pip.settle = { settled.append($0) }
        var checks: [@MainActor () -> Void] = []
        pip.later = { _, work in checks.append(work) }
        pip.mayReturnToInline(webView)
        await settle { forward() == 1 }
        #expect(!pip.handleClick(count: 2, owner: PictureInPicture.agent))
        #expect(settled.isEmpty)
        try? await Task.sleep(for: .milliseconds(300))
        let exits = try await webView.evaluateJavaScript("window.elioExits", in: nil, contentWorld: PictureInPicture.world)
        #expect(exits as? Int == 0 && forward() == 1)
        // Two seconds on, a double click is one again.
        pip.clock = { Date().addingTimeInterval(3) }
        #expect(pip.handleClick(count: 2, owner: PictureInPicture.agent))
        _ = (window, store)
    }

    // Grabbing the floating window's corner to resize it made WebKit ask to return: the video stays where the user is resizing it.
    @Test func aRequestWhileTheMouseIsDownLeavesTheVideoFloating() async throws {
        let (store, video, _) = storeWithFilInOtherSpace()
        let before = store.activeID
        let (pip, webView, window, forward) = pipFor(store, video)
        await load(webView)
        try await fakePiP(webView, mode: "picture-in-picture")
        await settle { pip.isActive(webView) }
        var down = true
        pip.buttonDown = { down }
        var checks: [@MainActor () -> Void] = []
        pip.later = { _, work in checks.append(work) }
        pip.mayReturnToInline(webView)
        if !checks.isEmpty { checks.removeFirst()() }
        down = false
        if !checks.isEmpty { checks.removeFirst()() }
        try? await Task.sleep(for: .milliseconds(300))
        let exits = try await webView.evaluateJavaScript("window.elioExits", in: nil, contentWorld: PictureInPicture.world)
        #expect(exits as? Int == 0 && forward() == 0)
        #expect(store.activeID == before && pip.isActive(webView))
        _ = window
    }

    // If WebKit lost the request, the page would show neither the video nor the floating window: Elio sends it back itself.
    @Test func aVideoStillFloatingAfterGoingBackIsSentBack() async throws {
        let (store, video, _) = storeWithFilInOtherSpace()
        let (pip, webView, window, forward) = pipFor(store, video)
        await load(webView)
        try await fakePiP(webView, mode: "picture-in-picture")
        await settle { pip.isActive(webView) }
        var checks: [@MainActor () -> Void] = []
        pip.later = { _, work in checks.append(work) }
        pip.windowShows = { _ in true }
        pip.mayReturnToInline(webView)
        await settle { forward() == 1 && !checks.isEmpty }
        checks.forEach { $0() }
        try? await Task.sleep(for: .milliseconds(300))
        let exits = try await webView.evaluateJavaScript("window.elioExits", in: nil, contentWorld: PictureInPicture.world)
        #expect(exits as? Int == 1)
        // Once back, nothing more is sent.
        try await fakePiP(webView, mode: "inline")
        await settle { !pip.isActive(webView) }
        pip.mayReturnToInline(webView)
        await settle { checks.count == 2 }
        checks.last?()
        try? await Task.sleep(for: .milliseconds(300))
        let after = try await webView.evaluateJavaScript("window.elioExits", in: nil, contentWorld: PictureInPicture.world)
        #expect(after as? Int == 1)
        _ = (window, store)
    }

    @Test func theCloseButtonPausesSoTheFilStaysPut() async throws {
        let (store, video, _) = storeWithFilInOtherSpace()
        let before = store.activeID
        let (pip, webView, window, forward) = pipFor(store, video)
        await load(webView)
        await settle { pip.isPlaying(webView) }
        _ = try await webView.evaluateJavaScript(Self.pauseAll)
        pip.mayReturnToInline(webView)
        try? await Task.sleep(for: .milliseconds(500))
        #expect(store.activeID == before)
        #expect(forward() == 0)
        _ = window
    }

    // A video you paused in its floating window still goes back to its page: WebKit waits for the page to show.
    @Test func backToThePageWorksForAVideoPausedBefore() async throws {
        let (store, video, there) = storeWithFilInOtherSpace()
        let (pip, webView, window, forward) = pipFor(store, video)
        await load(webView)
        await settle { pip.isPlaying(webView) }
        _ = try await webView.evaluateJavaScript(Self.pauseAll)
        await settle { !pip.isPlaying(webView) }
        try? await Task.sleep(for: .milliseconds(2500))
        pip.mayReturnToInline(webView)
        await settle { store.activeID == video.id }
        #expect(store.activeID == video.id && store.activeSpaceID == there.id)
        #expect(forward() == 1)
        _ = window
    }

    private func fakePiP(_ webView: WKWebView, mode: String) async throws {
        _ = try await webView.evaluateJavaScript("""
            (() => {
              const v = document.getElementById('large');
              if (!('elioMode' in window)) {
                window.elioExits = 0;
                Object.defineProperty(v, 'webkitPresentationMode', { get: () => window.elioMode });
                v.webkitSetPresentationMode = (m) => { window.elioExits++; };
              }
              window.elioMode = '\(mode)';
              document.dispatchEvent(new Event('webkitpresentationmodechanged'));
              return 1;
            })()
            """, in: nil, contentWorld: PictureInPicture.world)
    }

    @Test func onlyTheLatestEntryFloats() {
        typealias P = PictureInPicture
        #expect(P.floating(["a": 1, "b": 2], latest: 0) == ("b", 2))
        #expect(P.floating(["a": 1], latest: 2) == (nil, 2))
        #expect(P.floating([String: Double](), latest: 2) == (nil, 2))
        #expect(P.floating(["a": 1, "c": 3], latest: 2) == ("c", 3))
    }

    // One video floats at a time, and WebKit may not tell a hidden page that another video took its place.
    @Test func aVideoTakingPiPReleasesTheOneItReplaced() async throws {
        let (store, video, _) = storeWithFilInOtherSpace()
        let before = store.activeID
        let (pip, first, window, forward) = pipFor(store, video)
        let other = Fil(title: "Autre", spaceID: video.spaceID)
        store.fils.append(other)
        let session = FilSession(filID: other.id, configuration: first.configuration)
        store.sessions[other.id] = session
        let second = session.webView
        await load(first)
        await load(second)
        await settle { pip.isPlaying(first) && pip.isPlaying(second) }
        try await fakePiP(first, mode: "picture-in-picture")
        await settle { pip.isActive(first) }
        #expect(pip.isActive(first))
        try await fakePiP(second, mode: "picture-in-picture")
        await settle { pip.isActive(second) && !pip.isActive(first) }
        #expect(pip.isActive(second) && !pip.isActive(first))
        _ = try await first.evaluateJavaScript("document.getElementById('large').pause(); 1")
        try? await Task.sleep(for: .milliseconds(400))
        #expect(pip.isActive(second) && !pip.isActive(first))
        _ = try await first.evaluateJavaScript("document.getElementById('large').play(); 1")
        try await fakePiP(first, mode: "inline")
        try? await Task.sleep(for: .milliseconds(400))
        #expect(pip.isActive(second) && !pip.isActive(first))
        #expect(store.activeID == before && forward() == 0)
        _ = window
    }

    // Some players turn picture in picture off on their video, and pull it back into the page when it leaves anyway.
    @Test func aVideoItsSiteKeepsInThePageIsStillTaken() async throws {
        let pip = PictureInPicture()
        let (webView, window) = makeWebView(pip)
        await load(webView, html: """
        <!doctype html><body style="margin:0">
        <video id="kept" muted playsinline width="640" height="360" disablepictureinpicture></video>
        <video id="free" muted playsinline width="320" height="180"></video>
        <script>
        window.heard = [];
        for (const v of document.querySelectorAll('video')) {
          const c = document.createElement('canvas'); c.width = 64; c.height = 36;
          const g = c.getContext('2d');
          setInterval(() => { g.fillStyle = '#' + Math.floor(Math.random() * 4096).toString(16).padStart(3, '0'); g.fillRect(0, 0, 64, 36); }, 50);
          v.srcObject = c.captureStream(20);
          v.addEventListener('webkitpresentationmodechanged', () => window.heard.push(v.id));
        }
        window.tell = (id) => document.getElementById(id).dispatchEvent(new Event('webkitpresentationmodechanged', { bubbles: true }));
        </script>
        """)
        await settle { pip.isPlaying(webView) }
        let inElio = { (script: String) in try await webView.evaluateJavaScript(script, in: nil, contentWorld: PictureInPicture.world) as? String }
        let inPage = { (script: String) in try await webView.evaluateJavaScript(script) as? String }
        #expect(try await inElio("elioPiPBest()") == "free")
        #expect(try await inPage("tell('free'); tell('kept'); JSON.stringify(heard)") == #"["free","kept"]"#)
        _ = try await inPage("document.getElementById('free').remove(); ''")
        #expect(try await inElio("elioPiPBest()") == "kept")
        // The request itself is stubbed: no video really leaves the page.
        #expect(try await inElio("document.getElementById('kept').requestPictureInPicture = () => Promise.resolve(); elioPiP(true, false)") == "enter")
        #expect(try await inPage("String(document.getElementById('kept').disablePictureInPicture)") == "false")
        #expect(try await inPage("tell('kept'); JSON.stringify(heard)") == #"["free","kept"]"#)
        _ = window
    }

    @Test func leavingElioFloatsTheVideoOnThePageUntilElioComesBack() async throws {
        let (store, video, _) = storeWithFilInOtherSpace()
        let (pip, webView, window, _) = pipFor(store, video)
        store.activate(video.id)
        await load(webView, html: """
        <!doctype html><body style="margin:0">
        <video id="large" loop playsinline width="640" height="360" src="\(Self.fixture("silent-video-audio.mp4"))"></video>
        """)
        await settle { pip.playsSound(webView) }
        // What Elio asks of the page is recorded instead of run: no video really leaves it.
        _ = try await webView.evaluateJavaScript("window.elioAsks = []; window.elioPiP = (enter, sound) => { window.elioAsks.push([enter, !!sound]); }; 1",
                                                 in: nil, contentWorld: PictureInPicture.world)
        let asks = { try await webView.evaluateJavaScript("JSON.stringify(window.elioAsks)", in: nil, contentWorld: PictureInPicture.world) as? String }
        pip.appChanged(active: true)
        pip.appChanged(active: false)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(try await asks() == "[[true,true]]")
        try await fakePiP(webView, mode: "picture-in-picture")
        await settle { pip.isActive(webView) }
        pip.appChanged(active: false)
        pip.appChanged(active: true)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(try await asks() == "[[true,true],[false,false]]")
        _ = window
    }

    // On another display, or beside the app you went to, the page is still in sight: its video stays in it.
    // A web process that dies closes the floating video without a word from its page; the page loaded again can float once more.
    @Test func aPageWhoseProcessDiedCanFloatAgain() async throws {
        let pip = PictureInPicture()
        let (webView, window) = makeWebView(pip)
        await load(webView)
        await settle { pip.isPlaying(webView) }
        try await fakePiP(webView, mode: "picture-in-picture")
        await settle { pip.isActive(webView) }
        #expect(pip.isActive(webView))
        let pid = try #require(webView.value(forKey: "_webProcessIdentifier") as? Int32)
        try #require(pid > 0)
        Darwin.kill(pid, SIGKILL)
        try? await Task.sleep(for: .milliseconds(500))
        webView.navigationDelegate = nil
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://elio.test/"))
        try? await Task.sleep(for: .milliseconds(300))
        for _ in 0..<50 where webView.isLoading { try? await Task.sleep(for: .milliseconds(100)) }
        _ = try? await webView.evaluateJavaScript("Promise.all([...document.querySelectorAll('video')].map(v => v.play())).then(() => 1)")
        await settle { pip.isPlaying(webView) }
        #expect(pip.hasVideo(webView) && pip.isPlaying(webView))
        #expect(!pip.isActive(webView))
        _ = window
    }

    @Test func leavingElioLeavesTheVideoInAWindowStillInSight() async throws {
        let (store, video, _) = storeWithFilInOtherSpace()
        let (pip, webView, window, _) = pipFor(store, video)
        store.activate(video.id)
        await load(webView, html: """
        <!doctype html><body style="margin:0">
        <video id="large" loop playsinline width="640" height="360" src="\(Self.fixture("silent-video-audio.mp4"))"></video>
        """)
        await settle { pip.playsSound(webView) }
        _ = try await webView.evaluateJavaScript("window.elioAsks = []; window.elioPiP = (enter, sound) => { window.elioAsks.push([enter, !!sound]); }; 1",
                                                 in: nil, contentWorld: PictureInPicture.world)
        let asks = { try await webView.evaluateJavaScript("JSON.stringify(window.elioAsks)", in: nil, contentWorld: PictureInPicture.world) as? String }
        var inSight = true
        pip.windowShows = { _ in inSight }
        pip.appChanged(active: false)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(try await asks() == "[]")
        inSight = false
        pip.appChanged(active: false)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(try await asks() == "[[true,true]]")
        _ = window
    }

    // Some players pause as their page goes out of sight, a moment before or as the video floats.
    @Test func theVideoYouLeftPlaysOnWhenItsPlayerPausesIt() async throws {
        for early in [false, true] {
            let (store, video, _) = storeWithFilInOtherSpace()
            let (pip, webView, window, _) = pipFor(store, video)
            let delegate = PageLoad()
            webView.navigationDelegate = delegate
            webView.loadHTMLString("""
            <!doctype html><body style="margin:0">
            <video id="large" loop playsinline width="640" height="360" src="\(Self.fixture("silent-video-audio.mp4"))"></video>
            <script>
            window.pauses = 0;
            const v = document.getElementById('large');
            v.addEventListener('pause', () => pauses++);
            document.addEventListener('enterpictureinpicture', () => v.pause());
            </script>
            """, baseURL: URL(string: "https://elio.test/"))
            await delegate.wait()
            _ = try await webView.callAsyncJavaScript("await document.getElementById('large').play()", contentWorld: .page)
            await settle { pip.playsSound(webView) }
            try await fakeWebKitPiP(webView, dropsDeadVideo: false)
            if early { _ = try await webView.evaluateJavaScript("document.getElementById('large').pause(); 1") }
            pip.enter(webView, automatically: true)
            await settle { pip.isActive(webView) }
            try? await Task.sleep(for: .milliseconds(400))
            #expect(try await floatingVideo(webView) == "large", "early: \(early)")
            #expect(try await webView.evaluateJavaScript("pauses") as? Int ?? 0 >= 1, "early: \(early)")
            #expect(try await webView.evaluateJavaScript("document.getElementById('large').paused") as? Bool == false, "early: \(early)")
            _ = window
        }
    }

    @Test func aVideoPausedLongBeforeFloatsPaused() async throws {
        let (store, video, _) = storeWithFilInOtherSpace()
        let (pip, webView, window, _) = pipFor(store, video)
        await load(webView, html: """
        <!doctype html><body style="margin:0">
        <video id="large" loop playsinline width="640" height="360" src="\(Self.fixture("silent-video-audio.mp4"))"></video>
        """)
        await settle { pip.playsSound(webView) }
        try await fakeWebKitPiP(webView, dropsDeadVideo: false)
        _ = try await webView.evaluateJavaScript("document.getElementById('large').pause(); 1")
        try? await Task.sleep(for: .milliseconds(2500))
        pip.enter(webView, automatically: true)
        await settle { pip.isActive(webView) }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(try await floatingVideo(webView) == "large")
        #expect(try await webView.evaluateJavaScript("document.getElementById('large').paused") as? Bool == true)
        _ = window
    }

    @Test func aSecondRequestWhileTheVideoIsOnItsWayIsNotSent() async throws {
        let pip = PictureInPicture()
        let (webView, window) = makeWebView(pip)
        await load(webView)
        await settle { pip.isPlaying(webView) }
        let inElio = { (script: String) in try await webView.evaluateJavaScript(script, in: nil, contentWorld: PictureInPicture.world) as? String }
        _ = try await inElio("window.requests = 0; document.getElementById('large').requestPictureInPicture = () => { requests++; return new Promise(() => {}); }; ''")
        #expect(try await inElio("elioPiP(true, false)") == "enter")
        #expect(try await inElio("elioPiP(true, false)") == "already")
        _ = try await inElio("elioPiP(false); ''")
        #expect(try await inElio("elioPiP(true, false)") == "enter")
        #expect(try await inElio("String(requests)") == "2")
        _ = window
    }

    // A live player like TF1's: the stream keeps playing while an ad plays over it in a second video, emptied once it ends.
    // Both refuse picture in picture, and the ad is pulled back into the page when it leaves.
    private static var livePlayer: String { """
    <!doctype html><body style="margin:0">
    <div style="position:relative;width:820px;height:461px">
      <video id="content" loop playsinline disablepictureinpicture style="position:absolute;width:820px;height:461px" src="\(fixture("silent-video-audio.mp4"))"></video>
      <video id="ad" playsinline disablepictureinpicture style="position:absolute;width:820px;height:461px"></video>
    </div>
    <script>
    const ad = document.getElementById('ad');
    window.heard = 0;
    ad.addEventListener('webkitpresentationmodechanged', () => { heard++; ad.webkitSetPresentationMode('inline'); });
    window.adBreak = () => { ad.src = '\(fixture("silent-video-audio.mp4"))'; ad.loop = true; return ad.play(); };
    window.adEnd = () => { ad.pause(); ad.src = ''; ad.removeAttribute('src'); return 1; };
    </script>
    """ }

    // Stands in for WebKit's picture in picture in Elio's world: one element floats, and the page hears it as it would.
    // With dropsDeadVideo, WebKit ends picture in picture once the floating video is emptied.
    private func fakeWebKitPiP(_ webView: WKWebView, dropsDeadVideo: Bool) async throws {
        _ = try await webView.evaluateJavaScript("""
            (() => {
              const fake = window.fake = { element: null, entries: [] };
              const tell = (v, name) => { v.dispatchEvent(new Event(name, { bubbles: true })); v.dispatchEvent(new Event('webkitpresentationmodechanged', { bubbles: true })); };
              fake.set = (v) => {
                const old = fake.element;
                if (old === v) return;
                fake.element = v;
                if (old) tell(old, 'leavepictureinpicture');
                if (v) { fake.entries.push(v.id); tell(v, 'enterpictureinpicture'); }
              };
              Object.defineProperty(document, 'pictureInPictureElement', { configurable: true, get: () => fake.element });
              document.exitPictureInPicture = () => { fake.set(null); return Promise.resolve(); };
              for (const v of document.querySelectorAll('video')) {
                Object.defineProperty(v, 'webkitPresentationMode', { configurable: true, get: () => fake.element === v ? 'picture-in-picture' : 'inline' });
                v.requestPictureInPicture = () => { fake.set(v); return Promise.resolve(); };
                v.webkitSetPresentationMode = (m) => fake.set(m === 'picture-in-picture' ? v : fake.element === v ? null : fake.element);
                if (\(dropsDeadVideo)) v.addEventListener('emptied', () => { if (fake.element === v) fake.set(null); });
              }
              return 1;
            })()
            """, in: nil, contentWorld: PictureInPicture.world)
    }

    private func floatingVideo(_ webView: WKWebView) async throws -> String? {
        try await webView.evaluateJavaScript("fake.element ? fake.element.id : 'none'", in: nil, contentWorld: PictureInPicture.world) as? String
    }

    private func livePage() async throws -> (Store, Fil, PictureInPicture, WKWebView, NSWindow, () -> Int) {
        let (store, video, _) = storeWithFilInOtherSpace()
        let (pip, webView, window, forward) = pipFor(store, video)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString(Self.livePlayer, baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        _ = try await webView.callAsyncJavaScript("await document.getElementById('content').play()", contentWorld: .page)
        await settle { pip.playsSound(webView) }
        return (store, video, pip, webView, window, forward)
    }

    private func waitForFloating(_ webView: WKWebView, _ id: String) async throws -> String? {
        var floating: String?
        for _ in 0..<40 {
            floating = try await floatingVideo(webView)
            if floating == id { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return floating
    }

    @Test func whenThePageEmptiesTheFloatingVideoTheOneStillPlayingFloats() async throws {
        for drops in [false, true] {
            let (store, video, pip, webView, window, forward) = try await livePage()
            let before = store.activeID
            try await fakeWebKitPiP(webView, dropsDeadVideo: drops)
            // The ad floats when it is the only video playing, here with the stream paused.
            _ = try await webView.evaluateJavaScript("document.getElementById('content').pause(); 1")
            _ = try await webView.callAsyncJavaScript("await adBreak()", contentWorld: .page)
            try? await Task.sleep(for: .milliseconds(400))
            pip.enter(webView, automatically: true)
            await settle { pip.isActive(webView) }
            #expect(try await floatingVideo(webView) == "ad")
            #expect(try await webView.evaluateJavaScript("heard") as? Int == 0)
            _ = try await webView.callAsyncJavaScript("await document.getElementById('content').play(); adEnd()", contentWorld: .page)
            #expect(try await waitForFloating(webView, "content") == "content", "drops: \(drops)")
            await settle { pip.isActive(webView) }
            #expect(pip.isActive(webView))
            #expect(store.activeID == before && forward() == 0)
            store.activate(video.id)
            pip.activeChanged(from: nil, to: store.sessions[video.id], partner: nil)
            #expect(try await waitForFloating(webView, "none") == "none", "drops: \(drops)")
            #expect(try await webView.evaluateJavaScript("heard") as? Int == 0)
            _ = window
        }
    }

    // A player that pauses on its own, or loads the next episode in the same video, takes it out of picture in picture.
    @Test func whileYouAreAwayTheVideoFloatsAgainWhenItPlaysOn() async throws {
        let (store, video, _) = storeWithFilInOtherSpace()
        let before = store.activeID
        let (pip, webView, window, forward) = pipFor(store, video)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString("""
        <!doctype html><body style="margin:0">
        <video id="v" loop playsinline width="640" height="360" src="\(Self.fixture("silent-video-audio.mp4"))"></video>
        <script>
        const v = document.getElementById('v');
        window.nextEpisode = () => { v.src = v.src; return v.play(); };
        </script>
        """, baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        _ = try await webView.callAsyncJavaScript("await document.getElementById('v').play()", contentWorld: .page)
        await settle { pip.playsSound(webView) }
        try await fakeWebKitPiP(webView, dropsDeadVideo: true)
        pip.enter(webView, automatically: true)
        #expect(try await waitForFloating(webView, "v") == "v")
        await settle { pip.isActive(webView) }
        // Past the second in which Elio keeps the video it floated playing.
        try? await Task.sleep(for: .milliseconds(1200))

        _ = try await webView.evaluateJavaScript("document.getElementById('v').pause(); 1")
        _ = try await webView.evaluateJavaScript("fake.set(null); 1", in: nil, contentWorld: PictureInPicture.world)
        await settle { !pip.isActive(webView) }
        try? await Task.sleep(for: .milliseconds(400))
        #expect(try await floatingVideo(webView) == "none")
        _ = try await webView.callAsyncJavaScript("await document.getElementById('v').play()", contentWorld: .page)
        #expect(try await waitForFloating(webView, "v") == "v")
        await settle { pip.isActive(webView) }

        _ = try await webView.callAsyncJavaScript("await nextEpisode()", contentWorld: .page)
        await settle { !pip.isActive(webView) }
        #expect(try await waitForFloating(webView, "v") == "v")
        await settle { pip.isActive(webView) }
        #expect(store.activeID == before && forward() == 0)

        // Back on the page, a pause that takes the video out leaves it there.
        pip.windowShows = { _ in true }
        store.activate(video.id)
        pip.activeChanged(from: nil, to: store.sessions[video.id], partner: nil)
        #expect(try await waitForFloating(webView, "none") == "none")
        _ = try await webView.callAsyncJavaScript("await document.getElementById('v').play()", contentWorld: .page)
        try? await Task.sleep(for: .milliseconds(500))
        #expect(try await floatingVideo(webView) == "none")
        _ = window
    }

    // WebKit may keep an emptied video in picture in picture: its window shows nothing and the page a placeholder.
    @Test func anEmptiedVideoYouFloatedIsPutBack() async throws {
        let (store, _, pip, webView, window, forward) = try await livePage()
        let before = store.activeID
        try await fakeWebKitPiP(webView, dropsDeadVideo: false)
        _ = try await webView.evaluateJavaScript("document.getElementById('content').pause(); 1")
        _ = try await webView.callAsyncJavaScript("await adBreak()", contentWorld: .page)
        try? await Task.sleep(for: .milliseconds(400))
        pip.toggle(webView)
        await settle { pip.isActive(webView) }
        #expect(try await floatingVideo(webView) == "ad")
        _ = try await webView.callAsyncJavaScript("await document.getElementById('content').play(); adEnd()", contentWorld: .page)
        #expect(try await waitForFloating(webView, "none") == "none")
        #expect(!pip.isActive(webView))
        #expect(store.activeID == before && forward() == 0)
        _ = window
    }

    private func pipPanel() throws -> NSPanel {
        _ = dlopen("/System/Library/PrivateFrameworks/PIP.framework/PIP", RTLD_NOW)
        let type = try #require(NSClassFromString("PIPPanel") as? NSPanel.Type)
        return type.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180), styleMask: [.nonactivatingPanel], backing: .buffered, defer: true)
    }

    @Test func theVideoFliesBackOnceThePiPWindowHasMoved() async throws {
        let panel = try pipPanel()
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        #expect(PictureInPicture.isPiPWindow(panel) && !PictureInPicture.isPiPWindow(other))
        var calls = 0
        PictureInPicture.afterPiPWindowMoves(timeout: .seconds(30)) { calls += 1 }
        other.setFrameOrigin(NSPoint(x: 40, y: 40))
        #expect(calls == 0)
        panel.setFrameOrigin(NSPoint(x: 20, y: 98))
        #expect(calls == 1)
        panel.setFrameOrigin(NSPoint(x: 20, y: 100))
        #expect(calls == 1)

        var late = 0
        PictureInPicture.afterPiPWindowMoves(timeout: .milliseconds(50)) { late += 1 }
        await settle { late > 0 }
        #expect(late == 1)
        panel.setFrameOrigin(NSPoint(x: 20, y: 98))
        #expect(late == 1)
    }

    @Test func onlyADoubleClickOnPIPAgentsWindowOpensThePage() {
        #expect(PictureInPicture.opensPage(clicks: 2, owner: "com.apple.PIPAgent"))
        #expect(!PictureInPicture.opensPage(clicks: 1, owner: "com.apple.PIPAgent"))
        #expect(!PictureInPicture.opensPage(clicks: 3, owner: "com.apple.PIPAgent"))
        #expect(!PictureInPicture.opensPage(clicks: 2, owner: "com.apple.Safari"))
        #expect(!PictureInPicture.opensPage(clicks: 2, owner: nil))
    }

    @Test func doubleClickingThePiPWindowReturnsToTheFil() async throws {
        let (store, video, there) = storeWithFilInOtherSpace()
        let before = store.activeID
        let (pip, webView, window, forward) = pipFor(store, video)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        _ = try await webView.evaluateJavaScript("document.getElementById('large').play(); 1")
        try await fakePiP(webView, mode: "picture-in-picture")
        await settle { pip.isActive(webView) }
        #expect(pip.isActive(webView))

        let agent = PictureInPicture.agent
        #expect(!pip.handleClick(count: 1, owner: agent))
        #expect(!pip.handleClick(count: 2, owner: Bundle.main.bundleIdentifier))
        #expect(store.activeID == before && forward() == 0)

        var settled: [@MainActor () -> Void] = []
        pip.settle = { settled.append($0) }
        #expect(pip.handleClick(count: 2, owner: agent))
        #expect(store.activeID == video.id && store.activeSpaceID == there.id)
        #expect(forward() == 1)
        try? await Task.sleep(for: .milliseconds(300))
        let early = try await webView.evaluateJavaScript("window.elioExits", in: nil, contentWorld: PictureInPicture.world)
        #expect(early as? Int == 0 && settled.count == 1)
        settled.forEach { $0() }
        try? await Task.sleep(for: .milliseconds(300))
        let exits = try await webView.evaluateJavaScript("window.elioExits", in: nil, contentWorld: PictureInPicture.world)
        #expect(exits as? Int == 1)
        #expect(!pip.handleClick(count: 2, owner: agent))

        let reports = pip.frames[ObjectIdentifier(webView)]?.values.map(\.score)
        _ = try await webView.evaluateJavaScript("document.getElementById('large').width = 600; document.body.appendChild(document.createElement('div')); 1")
        await settle { pip.frames[ObjectIdentifier(webView)]?.values.map(\.score) != reports }
        #expect(pip.isActive(webView))

        try await fakePiP(webView, mode: "inline")
        await settle { pip.frames[ObjectIdentifier(webView)]?.values.contains(where: \.inPiP) == false }
        #expect(!pip.isActive(webView) && forward() == 1)
        #expect(!pip.handleClick(count: 2, owner: agent))
        _ = window
    }
}
