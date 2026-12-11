import SwiftUI
import WebKit

// Picture in picture for the page's main video. WebKit keeps it off in apps unless a private preference turns it on;
// without that preference Elio simply offers nothing.
@MainActor
@Observable
final class PictureInPicture: NSObject, WKScriptMessageHandler {
    static let shared = PictureInPicture()
    static let world = WKContentWorld.world(name: "elio-pip")
    static let autoKey = "autoPictureInPicture"
    private static let setter = NSSelectorFromString("_setAllowsPictureInPictureMediaPlayback:")

    static var isSupported: Bool { WKPreferences().responds(to: setter) }
    static var autoEnabled: Bool { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }

    struct Frame {
        let info: WKFrameInfo
        let score: Double
        let playing: Bool
        let sound: Bool
        let inPiP: Bool
        let entered: Double
    }

    enum AutoAction: Equatable { case enter, exit, none }

    // Each window's library, private ones included: a video goes back to the window its page belongs to.
    @ObservationIgnored let libraries = NSHashTable<Library>.weakObjects()
    @ObservationIgnored private(set) var frames: [ObjectIdentifier: [String: Frame]] = [:]
    private(set) var active: Set<ObjectIdentifier> = [] {
        didSet { if self === Self.shared, active.isEmpty != oldValue.isEmpty { PiPMover.shared.watch(!active.isEmpty) } }
    }
    @ObservationIgnored private var automatic: Set<ObjectIdentifier> = []
    @ObservationIgnored private var doubleClicks: Any?
    @ObservationIgnored private var restoring: Set<ObjectIdentifier> = []
    @ObservationIgnored private var returning: [ObjectIdentifier: Date] = [:]
    @ObservationIgnored var clock: () -> Date = { Date() }
    @ObservationIgnored var buttonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    @ObservationIgnored var later: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
    }
    @ObservationIgnored private(set) var refloat: Set<ObjectIdentifier> = []
    @ObservationIgnored private var latestEntry = 0.0

    static func enable(on preferences: WKPreferences) {
        guard preferences.responds(to: setter) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: setter), to: Setter.self)(preferences, setter, true)
    }

    func install(in configuration: WKWebViewConfiguration, store: Store?) {
        guard Self.isSupported else { return }
        if let library = store?.library { libraries.add(library) }
        Self.enable(on: configuration.preferences)
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(source: Self.newPage, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: Self.world))
        controller.add(self, contentWorld: Self.world, name: "elioPiP")
        guard doubleClicks == nil else { return }
        doubleClicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated { _ = self?.handleClick(count: event.clickCount, owner: Self.owner(under: NSEvent.mouseLocation)) }
        }
    }

    func watchApp() {
        for (name, active) in [(NSApplication.didResignActiveNotification, false), (NSApplication.didBecomeActiveNotification, true)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appChanged(active: active) }
            }
        }
        // Another app's window may cover Elio's only after Elio has resigned.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if !NSApp.isActive { self?.appChanged(active: false) } }
        }
    }

    @ObservationIgnored var windowShows: (WKWebView) -> Bool = { $0.window?.occlusionState.contains(.visible) == true }
    @ObservationIgnored var appActive: () -> Bool = { NSApp?.isActive ?? false }

    // Out of every window, or in one out of sight while you are in another app.
    func isAway(_ webView: WKWebView) -> Bool {
        let shown = libraries.allObjects.flatMap(\.windows).flatMap { [$0.activeSession, $0.splitPartner].compactMap { $0 } }
        guard shown.contains(where: { $0.webView === webView }) else { return true }
        return !appActive() && !windowShows(webView)
    }

    // The floating video is drawn by PIPAgent, not by Elio, so its clicks only reach a global monitor.
    nonisolated static let agent = "com.apple.PIPAgent"

    nonisolated static func opensPage(clicks: Int, owner: String?) -> Bool { clicks == 2 && owner == agent }

    static func owner(under point: NSPoint) -> String? {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard number > 0,
              let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]])?.first,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    func handleClick(count: Int, owner: String?) -> Bool {
        guard Self.opensPage(clicks: count, owner: owner) else { return false }
        // Clicking « back to the page » twice is a double click too: WebKit is already bringing that video back, a second exit would cross it.
        let returning = Set(self.returning.filter { clock().timeIntervalSince($0.value) < 2 }.keys)
        let webViews = active.subtracting(restoring).subtracting(returning).compactMap { id in frames[id]?.values.lazy.compactMap(\.info.webView).first }
        PiPMover.note("double click on the PiP: \(webViews.isEmpty ? (returning.isEmpty ? "nothing floats" : "left to WebKit, already returning") : "back to the page")")
        webViews.forEach(restore)
        return !webViews.isEmpty
    }

    // Same path as the window's « back to the page » button: show the fil first, then let the video fly back into it.
    func restore(_ webView: WKWebView) {
        let id = ObjectIdentifier(webView)
        guard active.contains(id), restoring.insert(id).inserted else { return }
        PiPMover.note("double click: back to \(Self.describe(webView)), then out of picture in picture once the window has moved")
        returnToPage(of: webView)
        settle { [weak self, weak webView] in
            if let self, let webView, self.restoring.contains(ObjectIdentifier(webView)) { self.exit(webView) }
        }
    }

    @ObservationIgnored var settle: (@escaping @MainActor () -> Void) -> Void = { PictureInPicture.afterPiPWindowMoves(then: $0) }

    // Showing the fil makes PIPAgent fit its window to the screen once more; flying back before that makes the video jump.
    static func afterPiPWindowMoves(timeout: Duration = .milliseconds(600), then done: @escaping @MainActor () -> Void) {
        let wait = PiPWindowWait(done)
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            wait.tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated { if isPiPWindow(window) { wait.finish() } }
            })
        }
        Task { try? await Task.sleep(for: timeout); wait.finish() }
    }

    static func isPiPWindow(_ window: NSWindow?) -> Bool { window.map { NSStringFromClass(type(of: $0)) == "PIPPanel" } ?? false }

    func isActive(_ webView: WKWebView?) -> Bool { webView.map { active.contains(ObjectIdentifier($0)) } ?? false }
    func hasVideo(_ webView: WKWebView?) -> Bool { webView.map { !(frames[ObjectIdentifier($0)] ?? [:]).isEmpty } ?? false }
    func isPlaying(_ webView: WKWebView) -> Bool { frames[ObjectIdentifier(webView)]?.values.contains(where: \.playing) ?? false }
    func playsSound(_ webView: WKWebView) -> Bool { frames[ObjectIdentifier(webView)]?.values.contains(where: \.sound) ?? false }

    func toggle(_ webView: WKWebView) {
        if isActive(webView) { exit(webView) } else { enter(webView, automatically: false) }
    }

    func enter(_ webView: WKWebView, automatically: Bool) {
        let id = ObjectIdentifier(webView)
        let all = Array((frames[id] ?? [:]).values)
        let candidates = automatically && all.contains(where: \.sound) ? all.filter(\.sound) : all
        guard let best = candidates.max(by: { $0.score < $1.score }) else { return }
        if automatically { automatic.insert(id) } else { automatic.remove(id) }
        webView.evaluateJavaScript("elioPiP(true, \(automatically))", in: best.info, in: Self.world) { result in
            PiPMover.note("asked \(Self.describe(webView)) to float \(best.info.isMainFrame ? "in the main frame" : "in a subframe"): \((try? result.get()).map { "\($0)" } ?? "the frame did not answer")")
        }
    }

    func exit(_ webView: WKWebView) {
        if isActive(webView) { PiPMover.note("Elio takes \(Self.describe(webView)) out of picture in picture") }
        for frame in (frames[ObjectIdentifier(webView)] ?? [:]).values {
            webView.evaluateJavaScript("elioPiP(false)", in: frame.info, in: Self.world)
        }
    }

    func release(_ webView: WKWebView) {
        let id = ObjectIdentifier(webView)
        if active.contains(id) { webView.closeAllMediaPresentations() }
        frames[id] = nil
        active.remove(id)
        automatic.remove(id)
        restoring.remove(id)
        returning[id] = nil
        refloat.remove(id)
    }

    // A video playing with sound in a fil you leave floats on; it comes back into the page when you return.
    // A fil muted from Elio still counts: its page would play sound.
    static func autoAction(enabled: Bool, sound: Bool, mutedFil: Bool, inPiP: Bool, automatic: Bool, shown: Bool) -> AutoAction {
        if shown { return inPiP && automatic ? .exit : .none }
        return enabled && (sound || mutedFil) && !inPiP ? .enter : .none
    }

    func activeChanged(from previous: FilSession?, to current: FilSession?, partner: FilSession?) {
        if let current, case .exit = Self.autoAction(enabled: Self.autoEnabled, sound: playsSound(current.webView),
                                                      mutedFil: false, inPiP: isActive(current.webView),
                                                      automatic: automatic.contains(ObjectIdentifier(current.webView)), shown: true) {
            exit(current.webView)
        }
        guard let previous, previous !== current, previous !== partner else { return }
        if floatsOn(previous) { enter(previous.webView, automatically: true) } else { noteStaysPut(previous, "fil left") }
    }

    private func noteStaysPut(_ session: FilSession, _ why: String) {
        guard PiPMover.trace != nil else { return }
        let videos = (frames[ObjectIdentifier(session.webView)] ?? [:]).values
            .map { "\($0.info.isMainFrame ? "main" : "sub") playing \($0.playing) sound \($0.sound) inPiP \($0.inPiP)" }
        PiPMover.note("\(why), nothing floats from \(Self.describe(session.webView)): fullscreen \(session.webView.fullscreenState != .notInFullscreen), window shows \(windowShows(session.webView)), muted fil \(session.media.muted), active \(isActive(session.webView)), videos [\(videos.joined(separator: "; "))]")
    }

    private func floatsOn(_ session: FilSession) -> Bool {
        let mutedFil = session.media.muted && session.media.playing && isPlaying(session.webView)
        return Self.autoAction(enabled: Self.autoEnabled, sound: playsSound(session.webView), mutedFil: mutedFil,
                               inPiP: isActive(session.webView), automatic: false, shown: false) == .enter
    }

    // Leaving Elio for another app leaves its pages too once their window is out of sight, on another display it is still watched:
    // the video of the window in front floats on, and comes back with Elio.
    func appChanged(active: Bool) {
        let shown = libraries.allObjects
            .flatMap { library in
                let front = library.frontWindow
                return [front].compactMap { $0 } + library.windows.filter { $0 !== front }
            }
            .flatMap { [$0.activeSession, $0.splitPartner].compactMap { $0 } }
        if active {
            for session in shown where isActive(session.webView) && automatic.contains(ObjectIdentifier(session.webView)) { exit(session.webView) }
        // A video in full screen stays there: on a second display it is still being watched.
        } else if let session = shown.first(where: { $0.webView.fullscreenState == .notInFullscreen && !windowShows($0.webView) && floatsOn($0) }) {
            enter(session.webView, automatically: true)
        } else {
            shown.forEach { noteStaysPut($0, "Elio left") }
        }
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { handle(message) }
    }

    private func handle(_ message: WKScriptMessage) {
        guard let webView = message.webView, let body = message.body as? [String: Any], let token = body["token"] as? String else { return }
        let id = ObjectIdentifier(webView)
        // A web process that dies never says its frames are gone; a new page in the main frame replaces them all.
        if body["type"] as? String == "page" {
            frames[id] = nil
        } else if body["type"] as? String == "gone" || (body["score"] as? Double ?? 0) <= 0 && body["inPiP"] as? Bool != true {
            frames[id]?[token] = nil
        } else {
            frames[id, default: [:]][token] = Frame(info: message.frameInfo, score: body["score"] as? Double ?? 0,
                                                     playing: body["playing"] as? Bool ?? false, sound: body["sound"] as? Bool ?? false,
                                                     inPiP: body["inPiP"] as? Bool ?? false, entered: body["entered"] as? Double ?? 0)
        }
        let entries = frames.compactMapValues { $0.values.filter(\.inPiP).map(\.entered).max() }
        let floating: ObjectIdentifier?
        (floating, latestEntry) = Self.floating(entries, latest: latestEntry)
        let now: Set<ObjectIdentifier> = floating.map { [$0] } ?? []
        if refloat.contains(id), !now.contains(id) { refloatIfAway(webView) }
        guard now != active else { return }
        PiPMover.note("floating: \(floating.flatMap { id in frames[id]?.values.lazy.compactMap(\.info.webView).first }.map(Self.describe) ?? "nothing")")
        refloat.subtract(now)
        let left = active.subtracting(now)
        active = now
        let wasAutomatic = automatic.contains(id)
        automatic.subtract(left)
        let wasRestoring = restoring.contains(id)
        restoring.subtract(left)
        for gone in left { returning[gone] = nil }
        guard left.contains(id), floating == nil, !wasRestoring else { return }
        // A player that pauses, or moves on to the next episode, takes its video out of picture in picture:
        // while you are still away, the video floats again as soon as it plays with sound.
        if wasAutomatic, isAway(webView) {
            refloat.insert(id)
            refloatIfAway(webView)
            return
        }
        // The page dropped the floating video, not you: the one it plays now floats in its place, or nothing is left floating.
        if body["died"] as? Bool == true {
            if wasAutomatic { enter(webView, automatically: true) } else { exit(webView) }
            return
        }
        guard isPlaying(webView) else { return }
        returnToPage(of: webView)
    }

    private func refloatIfAway(_ webView: WKWebView) {
        let id = ObjectIdentifier(webView)
        if !isAway(webView) {
            refloat.remove(id)
        } else if active.isEmpty, playsSound(webView) {
            enter(webView, automatically: true)
        }
    }

    // One video floats at a time, and a hidden page may never hear that another one took its place,
    // so only the latest entry counts; an older one still reporting PiP is stale.
    nonisolated static func floating<ID>(_ entries: [ID: Double], latest: Double) -> (ID?, Double) {
        guard let top = entries.max(by: { $0.value < $1.value }), top.value >= latest else { return (nil, latest) }
        return (top.key, top.value)
    }

    // WebKit asks before the video flies back into a page that is not on screen, and only lets it fly once the page shows.
    // « Back to the page » leaves the video as it was; the close button pauses it first, so it leaves the fil alone.
    // A video paused more than half a second ago was paused before the click.
    // The floating video may live in a frame of its own, a player's iframe: that frame is the one to ask.
    func mayReturnToInline(_ webView: WKWebView) {
        // A button acts when it is let go: with the mouse still down, the user is resizing or moving the floating window.
        if buttonDown() {
            PiPMover.note("WebKit asks to return \(Self.describe(webView)) while the mouse is down on the PiP: left floating")
            return afterRelease(webView)
        }
        let id = ObjectIdentifier(webView)
        returning[id] = clock()
        let frame = frames[id]?.values.first(where: \.inPiP)?.info
        PiPMover.note("WebKit asks to return \(Self.describe(webView)), floating in \(frame.map { $0.isMainFrame ? "the main frame" : "a subframe" } ?? "no known frame")")
        webView.evaluateJavaScript("elioPiPGoesBack()", in: frame, in: Self.world) { [weak self] result in
            guard let self else { return }
            guard case .success(let back) = result, back as? Bool == true else {
                return PiPMover.note("left in place: \((try? result.get()).map { "\($0)" } ?? "the frame did not answer"), taken as the close button")
            }
            self.returnToPage(of: webView)
            self.makeSureItIsBack(webView)
        }
    }

    // Should WebKit have taken the video out anyway, the page shows it.
    private func afterRelease(_ webView: WKWebView, checks: Int = 50) {
        later(0.2) { [weak self, weak webView] in
            guard let self, let webView else { return }
            if self.buttonDown(), checks > 0 { return self.afterRelease(webView, checks: checks - 1) }
            if !self.isActive(webView) { self.returnToPage(of: webView) }
        }
    }

    // WebKit can lose the request when a second one crosses it: the page then shows neither the video nor the floating window.
    func makeSureItIsBack(_ webView: WKWebView) {
        later(1.5) { [weak self, weak webView] in
            guard let self, let webView, self.isActive(webView), !self.isAway(webView) else { return }
            PiPMover.note("still floating 1.5 s after going back to \(Self.describe(webView)): sent back by Elio")
            self.exit(webView)
        }
    }

    static func describe(_ webView: WKWebView) -> String { webView.url?.host() ?? "a page" }

    func returnToPage(of webView: WKWebView) {
        guard let library = libraries.allObjects.first(where: { $0.sessions.values.contains { $0.webView === webView } }),
              let fil = library.sessions.first(where: { $0.value.webView === webView })?.key else {
            return PiPMover.note("back to the page: no fil holds \(Self.describe(webView)) any more")
        }
        let shown = library.window(showing: fil) != nil
        if !shown { library.frontWindow?.activate(fil) }
        PiPMover.note("back to the page: \(shown ? "already in a window" : "shown in the front window"), bringing Elio forward")
        bringForward(library.window(showing: fil)?.window)
    }

    @ObservationIgnored var bringForward: (NSWindow?) -> Void = { PictureInPicture.bringElioForward($0) }

    // The click landed in the PiP window, another process, so NSApp.activate() is refused; LaunchServices acts like a Dock click.
    static func bringElioForward(_ shown: NSWindow?) {
        if let window = shown ?? NSApp.windows.first(where: { $0.canBecomeMain }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            let behavior = window.collectionBehavior
            if !window.isOnActiveSpace { window.collectionBehavior.insert(.moveToActiveSpace) }
            window.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { window.collectionBehavior = behavior }
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if error != nil { DispatchQueue.main.async { NSApp.activate() } }
        }
    }

    static let newPage = "try { webkit.messageHandlers.elioPiP.postMessage({ type: 'page', token: '' }); } catch (e) {}"

    static let script = """
    (() => {
      if (window.elioPiP) return;
      const token = Math.random().toString(36).slice(2);
      const post = (m) => { try { webkit.messageHandlers.elioPiP.postMessage(Object.assign({ token }, m)); } catch (e) {} };
      const videos = () => Array.from(document.querySelectorAll('video'));
      // After its player swaps or pauses the video, WebKit may still name as floating one that is back in the page.
      const floats = v => !v.webkitPresentationMode || v.webkitPresentationMode === 'picture-in-picture';
      const floating = () => [document.pictureInPictureElement, ...videos()].find(v => v instanceof HTMLVideoElement && floats(v) && (v === document.pictureInPictureElement || v.webkitPresentationMode === 'picture-in-picture'));
      // A player empties or drops the video it is done with, an ad at its end; that one floats nothing any more.
      const dead = v => !v.isConnected || !v.srcObject && v.readyState === 0 && (v.networkState === v.NETWORK_EMPTY || v.networkState === v.NETWORK_NO_SOURCE);
      const current = () => { const v = floating(); return v && !dead(v) ? v : null; };
      // A video known to have no sound track is as silent as a muted one; unknown counts as sound.
      // A player loading its next episode or resuming starts its counts over: a video heard once still has sound.
      const heard = new WeakSet();
      const hasSound = v => {
        const known = v.readyState < 1 || !v.audioTracks || v.audioTracks.length > 0 || v.webkitAudioDecodedByteCount > 0;
        if (known && v.readyState >= 1) heard.add(v);
        return known || heard.has(v);
      };
      const audible = v => !v.paused && !v.ended && !v.muted && v.volume > 0 && hasSound(v);
      const best = (sound) => {
        let pick = null, top = 0;
        for (const v of videos()) {
          if (v.readyState === 0 || sound && !audible(v)) continue;
          const r = v.getBoundingClientRect();
          const area = Math.max(0, r.width) * Math.max(0, r.height);
          if (area < 120 * 68) continue;
          // A video its site keeps out of picture in picture comes after one that plays freely.
          const score = area + (v.paused ? 0 : 2e9) + (v.disablePictureInPicture ? 0 : 1e9);
          if (score > top) { top = score; pick = v; }
        }
        return [pick, top];
      };
      let last = '', entered = 0, shown = null;
      const report = () => {
        const [v, score] = best();
        const now = current();
        const inPiP = !!now;
        const died = !inPiP && !!shown && dead(shown);
        shown = now;
        if (!inPiP) entered = 0; else if (!entered) { entered = Date.now(); asked = 0; }
        const m = { type: 'state', score, playing: !!(v && !v.paused), sound: !!best(true)[0], inPiP, entered, died };
        const key = JSON.stringify(m);
        if (key === last) return;
        last = key;
        post(m);
      };
      let pending = 0;
      const soon = () => { clearTimeout(pending); pending = setTimeout(report, 150); };
      const lastPlayed = new WeakMap();
      for (const e of ['timeupdate', 'pause'])
        document.addEventListener(e, (event) => { if (event.target instanceof HTMLVideoElement) lastPlayed.set(event.target, Date.now()); }, true);
      const playedLately = (v, within = 1000) => Date.now() - (lastPlayed.get(v) || 0) < within;
      // A player may pause as its page goes out of sight, just before or as the video floats: the one you were watching plays on.
      const playOn = (v) => {
        const until = Date.now() + 1000;
        const resume = () => { if (Date.now() < until && v.paused && !v.ended) v.play().catch(() => {}); };
        resume();
        v.addEventListener('pause', resume);
        setTimeout(() => v.removeEventListener('pause', resume), 1000);
      };
      let asked = 0;
      for (const e of ['play', 'playing', 'pause', 'ended', 'emptied', 'loadedmetadata', 'resize',
                       'volumechange', 'enterpictureinpicture', 'leavepictureinpicture', 'webkitpresentationmodechanged'])
        document.addEventListener(e, soon, true);
      // The site of a video taken out against its wish would pull it straight back: it does not hear about it.
      const taken = new WeakSet();
      for (const e of ['enterpictureinpicture', 'leavepictureinpicture', 'webkitpresentationmodechanged'])
        window.addEventListener(e, (event) => {
          if (!taken.has(event.target)) return;
          event.stopImmediatePropagation();
          soon();
        }, true);
      new MutationObserver(soon).observe(document.documentElement, { childList: true, subtree: true });
      window.addEventListener('pagehide', () => post({ type: 'gone' }));
      window.elioPiP = (enter, sound) => {
        const now = current();
        if (!enter) {
          asked = 0;
          const element = document.pictureInPictureElement;
          if (element) document.exitPictureInPicture().catch(() => {});
          for (const v of videos()) if (v !== element && v.webkitPresentationMode === 'picture-in-picture') v.webkitSetPresentationMode('inline');
          return 'exit';
        }
        // Until the video is floating it does not say so: a second request meanwhile would ask WebKit again.
        if (now || Date.now() - asked < 1500) return 'already';
        const v = (sound && best(true)[0]) || best()[0];
        if (!v) return 'none';
        asked = Date.now();
        if (sound && (!v.paused || playedLately(v))) playOn(v);
        if (v.disablePictureInPicture) {
          v.disablePictureInPicture = false;
          taken.add(v);
        }
        const legacy = () => v.webkitSetPresentationMode && v.webkitSetPresentationMode('picture-in-picture');
        if (v.requestPictureInPicture) v.requestPictureInPicture().catch(legacy); else legacy();
        return 'enter';
      };
      window.elioPiPBest = (sound) => { const [v] = best(sound); return v ? (v.id || 'video') : null; };
      // The close button pauses a few milliseconds before WebKit asks; a player that paused on its own did so earlier.
      window.elioPiPGoesBack = () => { const v = current() || best()[0]; return !!(v && (!v.paused || !playedLately(v, 500))); };
      report();
    })();
    """
}

extension Store {
    func togglePictureInPicture() {
        guard let webView = activeSession?.webView else { return }
        PictureInPicture.shared.toggle(webView)
    }

    func pipRows(_ query: String) -> [CoucheRow] {
        let pip = PictureInPicture.shared
        guard PictureInPicture.isSupported, let webView = activeSession?.webView else { return [] }
        let words = ["image", "pip", "video", "flottant", "flottante", "picture"]
        let folded = Self.fold(query)
        guard query.isEmpty ? pip.isActive(webView) || pip.isPlaying(webView)
                : pip.hasVideo(webView) && folded.split(separator: " ").contains(where: { word in word.count >= 3 && words.contains { $0.hasPrefix(word) } })
        else { return [] }
        return [pip.isActive(webView)
            ? CoucheRow(id: "pip", icon: "pip.exit", title: "Quitter l’image dans l’image", badge: "⌥⌘P", action: .pictureInPicture)
            : CoucheRow(id: "pip", icon: "pip.enter", title: "Image dans l’image", detail: "La vidéo flotte au-dessus de tes fenêtres",
                        badge: "⌥⌘P", action: .pictureInPicture)]
    }
}

@MainActor
private final class PiPWindowWait {
    var tokens: [NSObjectProtocol] = []
    private var done: (@MainActor () -> Void)?
    init(_ done: @escaping @MainActor () -> Void) { self.done = done }

    func finish() {
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens = []
        let done = self.done
        self.done = nil
        done?()
    }
}
