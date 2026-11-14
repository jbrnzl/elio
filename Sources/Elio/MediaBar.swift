import SwiftUI

struct MediaBarCandidate {
    let id: UUID
    let playing: Bool
    let paused: Bool
    let heardAt: Date?
}

extension Store {
    static let mediaBarPauseWindow: TimeInterval = 5 * 60

    static func mediaBarPick(_ candidates: [MediaBarCandidate], hidden: Set<UUID>, now: Date) -> UUID? {
        candidates
            .filter { !hidden.contains($0.id) }
            .filter { $0.playing || ($0.paused && $0.heardAt.map { now.timeIntervalSince($0) < mediaBarPauseWindow } == true) }
            .max { ($0.heardAt ?? .distantPast) < ($1.heardAt ?? .distantPast) }?
            .id
    }

    // The fil playing, or just paused, that no window is showing.
    func mediaBarFil(at now: Date) -> UUID? {
        let candidates = sessions.map { id, s in
            MediaBarCandidate(id: id, playing: s.media.playing, paused: s.nowPlaying?.state == .paused, heardAt: s.mediaHeardAt)
        }
        return Self.mediaBarPick(candidates, hidden: onScreen, now: now)
    }
}

struct MediaBar: View {
    @Environment(Store.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Group {
                if let id = store.mediaBarFil(at: context.date), let session = store.sessions[id] {
                    MediaBarCard(id: id, session: session)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3, bounce: 0.15), value: store.mediaBarFil(at: context.date))
        }
    }
}

private struct MediaBarCard: View {
    @Environment(Store.self) private var store
    let id: UUID
    let session: FilSession
    @State private var hover = false

    var body: some View {
        let fil = store.fils.first { $0.id == id }
        let now = session.nowPlaying
        let title = now?.title.isEmpty == false ? now!.title : session.webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? fil?.title ?? ""
        let site = (session.url ?? fil?.currentURL)?.host(percentEncoded: false)?.replacing(/^www\./, with: "") ?? ""
        let playing = now.map { $0.state == .playing } ?? session.media.playing
        HStack(spacing: 2) {
            Button { store.activate(id) } label: {
                HStack(spacing: 8) {
                    FaviconView(url: session.url ?? fil?.currentURL, title: fil?.title ?? title)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Text(site)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(now?.artist.isEmpty == false ? "\(title) — \(now!.artist)" : title)
            Group {
                if hover, now?.actions.contains(.previoustrack) == true {
                    Button { session.mediaAction(.previoustrack) } label: { Image(systemName: "backward.fill") }
                        .help("Piste précédente")
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
                Button { session.mediaAction(playing ? .pause : .play) } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .contentTransition(.symbolEffect(.replace))
                }
                .help(playing ? "Pause" : "Lecture")
                if hover, now?.actions.contains(.nexttrack) == true {
                    Button { session.mediaAction(.nexttrack) } label: { Image(systemName: "forward.fill") }
                        .help("Piste suivante")
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
                Button { store.toggleSound(id) } label: {
                    Image(systemName: session.media.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .contentTransition(.symbolEffect(.replace))
                }
                .help(session.media.muted ? "Réactiver le son" : "Couper le son")
            }
            .buttonStyle(IconButtonStyle(width: 24, height: 24))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
        }
        .padding(.trailing, 4)
        .frame(height: 40)
        .background(.primary.opacity(0.045), in: .rect(cornerRadius: 9))
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.18), value: hover)
        .padding(.horizontal, 6)
    }
}
