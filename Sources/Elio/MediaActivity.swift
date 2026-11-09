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

// Tells each fil when its page plays sound, and mutes it. Web Audio is not seen.
@MainActor
final class MediaWatch: NSObject, WKScriptMessageHandler {
    static let shared = MediaWatch()
    static let world = WKContentWorld.world(name: "elio-media")
    private let sessions = NSMapTable<WKWebView, FilSession>.weakToWeakObjects()

    func install(in controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
        controller.add(self, contentWorld: Self.world, name: "elioMedia")
    }

    func register(_ session: FilSession) {
        sessions.setObject(session, forKey: session.webView)
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let webView = message.webView, let session = sessions.object(forKey: webView),
                  let body = message.body as? [String: Any], let id = body["id"] as? String,
                  let playing = body["playing"] as? Bool else { return }
            session.mediaReported(frame: id, info: message.frameInfo, playing: playing)
        }
    }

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
    }

    private func mute(_ frame: WKFrameInfo, _ on: Bool) {
        webView.evaluateJavaScript("__elioMute(\(on))", in: frame, in: MediaWatch.world, completionHandler: nil)
    }
}
