import SwiftUI
import WebKit

struct MediaActivity: Equatable {
    var playing = false
    var muted = false
    var camera = WKMediaCaptureState.none
    var microphone = WKMediaCaptureState.none

    var indicator: MediaIndicator? {
        if camera != .none { return .camera(muted: camera == .muted) }
        if microphone != .none { return .microphone(muted: microphone == .muted) }
        if muted { return .muted }
        return playing ? .sound : nil
    }

    var isCapturing: Bool { camera != .none || microphone != .none }
}

enum MediaIndicator: Hashable {
    case camera(muted: Bool), microphone(muted: Bool), sound, muted

    var rank: Int {
        switch self {
        case .camera: 3
        case .microphone: 2
        case .sound: 1
        case .muted: 0
        }
    }

    static func strongest(_ indicators: some Sequence<MediaIndicator?>) -> MediaIndicator? {
        indicators.compactMap { $0 }.max { $0.rank < $1.rank }
    }

    var symbol: String {
        switch self {
        case .camera(let muted): muted ? "video.slash.fill" : "video.fill"
        case .microphone(let muted): muted ? "mic.slash.fill" : "mic.fill"
        case .sound: "speaker.wave.2.fill"
        case .muted: "speaker.slash.fill"
        }
    }

    // The colours of the macOS menu-bar privacy dots.
    var style: AnyShapeStyle {
        switch self {
        case .camera: AnyShapeStyle(Color.green)
        case .microphone: AnyShapeStyle(Color.orange)
        case .sound: AnyShapeStyle(.secondary)
        case .muted: AnyShapeStyle(.tertiary)
        }
    }

    var label: String {
        switch self {
        case .camera(let muted): muted ? "Caméra en pause" : "Caméra utilisée"
        case .microphone(let muted): muted ? "Micro coupé" : "Micro utilisé"
        case .sound: "Joue du son"
        case .muted: "Son coupé"
        }
    }

    var action: String {
        switch self {
        case .camera(let muted): muted ? "Réactiver la caméra" : "Mettre la caméra en pause"
        case .microphone(let muted): muted ? "Réactiver le micro" : "Couper le micro"
        case .sound: "Couper le son"
        case .muted: "Réactiver le son"
        }
    }
}

struct MediaIcon: View {
    let indicator: MediaIndicator

    var body: some View {
        Image(systemName: indicator.symbol)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(indicator.style)
            .contentTransition(.symbolEffect(.replace))
    }
}

// What the page says it plays, through navigator.mediaSession, and whether it was paused.
struct NowPlaying: Equatable {
    enum State: String { case none, paused, playing
        var rank: Int { self == .playing ? 2 : self == .paused ? 1 : 0 }
    }
    enum Action: String { case play, pause, previoustrack, nexttrack }

    var state = State.none
    var title = ""
    var artist = ""
    var actions: Set<Action> = []

    init(state: State = .none, title: String = "", artist: String = "", actions: Set<Action> = []) {
        self.state = state
        self.title = title
        self.artist = artist
        self.actions = actions
    }

    init?(_ body: [String: Any]) {
        guard let state = (body["state"] as? String).flatMap(State.init), state != .none else { return nil }
        self.state = state
        title = (body["title"] as? String) ?? ""
        artist = (body["artist"] as? String) ?? ""
        actions = Set(((body["actions"] as? [String]) ?? []).compactMap(Action.init))
    }
}

// Tells each fil when its page plays sound, and mutes it. Web Audio is not seen.
@MainActor
final class MediaWatch: NSObject, WKScriptMessageHandler {
    static let shared = MediaWatch()
    static let world = WKContentWorld.world(name: "elio-media")
    private let sessions = NSMapTable<WKWebView, FilSession>.weakToWeakObjects()

    func install(in controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
        controller.add(self, contentWorld: Self.world, name: "elioMedia")
        controller.addUserScript(WKUserScript(source: Self.nowPlayingScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        controller.add(self, contentWorld: .page, name: "elioNowPlaying")
    }

    func register(_ session: FilSession) {
        sessions.setObject(session, forKey: session.webView)
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            if message.name == "elioNowPlaying" {
                guard let webView = message.webView, let session = sessions.object(forKey: webView),
                      let body = message.body as? [String: Any], let id = body["id"] as? String else { return }
                session.nowPlayingReported(frame: id, info: message.frameInfo, NowPlaying(body))
                return
            }
            guard let webView = message.webView, let session = sessions.object(forKey: webView),
                  let body = message.body as? [String: Any], let id = body["id"] as? String,
                  let playing = body["playing"] as? Bool else { return }
            session.mediaReported(frame: id, info: message.frameInfo, playing: playing)
        }
    }

    // In the page's own world, where the site's mediaSession handlers live; it leaves nothing the site can see but __elioMediaAction.
    static let nowPlayingScript = #"""
    (() => {
      if (!window.MediaSession || !window.webkit?.messageHandlers?.elioNowPlaying) return;
      const port = webkit.messageHandlers.elioNowPlaying;
      const post = port.postMessage.bind(port);
      const id = Math.random().toString(36).slice(2);
      const handlers = new Map();
      const played = new Set();
      const actions = ['play', 'pause', 'previoustrack', 'nexttrack'];
      const proto = MediaSession.prototype;
      const set = proto.setActionHandler;
      Object.defineProperty(proto, 'setActionHandler', { ...Object.getOwnPropertyDescriptor(proto, 'setActionHandler'), value: new Proxy(set, {
        apply(target, self, args) {
          const result = Reflect.apply(target, self, args);
          if (actions.includes(args[0])) { if (typeof args[1] === 'function') handlers.set(args[0], args[1]); else handlers.delete(args[0]); report(); }
          return result;
        }
      }) });
      const meta = Object.getOwnPropertyDescriptor(proto, 'metadata');
      if (meta?.set) Object.defineProperty(proto, 'metadata', { ...meta, set: new Proxy(meta.set, {
        apply(target, self, args) { const result = Reflect.apply(target, self, args); report(); return result; }
      }) });
      const playing = m => !m.paused && !m.ended;
      let last = '', timer = null;
      const send = () => {
        for (const m of played) if (!m.isConnected && !playing(m)) played.delete(m);
        const media = [...played];
        const state = media.some(playing) ? 'playing' : media.length ? 'paused' : 'none';
        const m = navigator.mediaSession.metadata;
        const body = { id, state, title: m?.title || '', artist: m?.artist || '', actions: [...handlers.keys()] };
        const key = JSON.stringify(body);
        if (key === last) return;
        last = key;
        post(body);
      };
      const report = () => { clearTimeout(timer); timer = setTimeout(send, 200); };
      for (const type of ['play', 'playing', 'pause', 'ended', 'emptied', 'loadedmetadata'])
        document.addEventListener(type, e => {
          if (!(e.target instanceof HTMLMediaElement)) return;
          if (type === 'play' || type === 'playing') played.add(e.target);
          else if (type === 'emptied' && e.target.paused) played.delete(e.target);
          report();
        }, true);
      Object.defineProperty(window, '__elioMediaAction', { value: action => {
        last = '';
        report();
        const handler = handlers.get(action);
        if (handler) return void handler({ action });
        if (action === 'pause') for (const m of played) if (playing(m)) m.pause();
        if (action === 'play') for (const m of played) if (m.isConnected && m.paused) m.play().catch(report);
      }, enumerable: false, configurable: false, writable: false });
      addEventListener('pagehide', () => { clearTimeout(timer); played.clear(); send(); });
    })()
    """#

    static let script = #"""
    (() => {
      const id = Math.random().toString(36).slice(2);
      const silenced = new WeakSet();
      const seen = new Set();
      const types = ['play', 'playing', 'pause', 'ended', 'volumechange', 'emptied', 'loadedmetadata', 'loadeddata'];
      let muted = false, last = false, timer = null;
      const media = () => {
        for (const m of seen) if (!m.isConnected && (m.paused || m.ended)) seen.delete(m);
        return new Set([...document.querySelectorAll('audio, video'), ...seen]);
      };
      // A video with no sound track (silent loops, muted ads) plays without sound.
      const hasSound = m => m.readyState < 1 || !m.audioTracks || m.audioTracks.length > 0 || m.webkitAudioDecodedByteCount > 0;
      const audible = m => !m.paused && !m.ended && m.volume > 0 && (!m.muted || silenced.has(m)) && hasSound(m);
      const send = playing => { last = playing; webkit.messageHandlers.elioMedia.postMessage({ id, playing }); };
      const report = () => {
        clearTimeout(timer);
        const now = [...media()].some(audible);
        if (now && !last) return send(true);
        timer = setTimeout(() => { if (now !== last) send(now); }, 300);
      };
      const silence = m => { if (muted && !m.muted) { silenced.add(m); m.muted = true; } };
      // Events of an element taken out of the page no longer reach the document.
      const detached = e => { if (!e.target.isConnected) { silence(e.target); report(); } };
      const watch = m => {
        if (seen.has(m)) return;
        seen.add(m);
        for (const type of types) m.addEventListener(type, detached);
      };
      for (const type of types)
        document.addEventListener(type, e => {
          if (e.target instanceof HTMLMediaElement) { watch(e.target); silence(e.target); report(); }
        }, true);
      window.__elioMute = on => {
        muted = on;
        for (const m of media()) {
          if (on) silence(m);
          else if (silenced.has(m)) { silenced.delete(m); m.muted = false; }
        }
      };
      addEventListener('pagehide', () => { if (last) send(false); });
    })()
    """#
}

extension FilSession {
    func mediaReported(frame id: String, info: WKFrameInfo, playing: Bool) {
        mediaFrames[id] = (info, playing)
        if playing && media.muted { mute(info, true) }
        media.playing = mediaFrames.values.contains { $0.playing }
    }

    func setMuted(_ muted: Bool) {
        media.muted = muted
        for frame in mediaFrames.values { mute(frame.info, muted) }
    }

    func toggleCaptureMute() {
        if media.camera != .none {
            webView.setCameraCaptureState(media.camera == .muted ? .active : .muted, completionHandler: nil)
        }
        if media.microphone != .none {
            webView.setMicrophoneCaptureState(media.microphone == .muted ? .active : .muted, completionHandler: nil)
        }
    }

    func syncCapture() {
        media.camera = webView.cameraCaptureState
        media.microphone = webView.microphoneCaptureState
    }

    func forgetMediaFrames() {
        mediaFrames = [:]
        media.playing = false
        nowPlayingFrames = [:]
        nowPlaying = nil
    }

    func nowPlayingReported(frame id: String, info: WKFrameInfo, _ state: NowPlaying?) {
        nowPlayingFrames[id] = state.map { (info, $0, .now) }
        // The frame that plays, else the one paused last.
        let best = nowPlayingFrames.values.max { a, b in
            (a.state.state.rank, a.at, a.info.isMainFrame ? 1 : 0) < (b.state.state.rank, b.at, b.info.isMainFrame ? 1 : 0)
        }
        nowPlaying = best?.state
        nowPlayingFrame = best?.info
    }

    func mediaAction(_ action: NowPlaying.Action) {
        guard let frame = nowPlayingFrame else { return }
        // The page reports back within a few hundred ms; until then the button shows what was asked.
        if action == .play || action == .pause { nowPlaying?.state = action == .play ? .playing : .paused }
        webView.evaluateJavaScript("window.__elioMediaAction?.('\(action.rawValue)')", in: frame, in: .page, completionHandler: nil)
    }

    private func mute(_ frame: WKFrameInfo, _ on: Bool) {
        webView.evaluateJavaScript("__elioMute(\(on))", in: frame, in: MediaWatch.world, completionHandler: nil)
    }
}
