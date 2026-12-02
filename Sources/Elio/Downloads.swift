import AppKit
import WebKit

struct DownloadItem: Codable, Identifiable, Equatable {
    enum State: String, Codable {
        case running, done, failed
    }

    var id = UUID()
    var name: String
    var file: URL
    var source: URL?
    var date: Date
    var state: State
}

@MainActor
@Observable
final class DownloadManager: NSObject, WKDownloadDelegate {
    static let kept = 30
    static let writes = DispatchQueue(label: "elio.downloads")
    var items: [DownloadItem] = []
    var progress: [UUID: Double] = [:]
    @ObservationIgnored var onEvent: ((String, URL?) -> Void)?
    @ObservationIgnored var folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    // Private windows have none: their list goes with the window.
    @ObservationIgnored private var listURL: URL?
    @ObservationIgnored private var running: [ObjectIdentifier: (id: UUID, download: WKDownload?)] = [:]
    @ObservationIgnored private var watching = false
    // A download stops with the page that started it: a preview or a window it closed keeps its web view until the file is in.
    @ObservationIgnored private var holding: [ObjectIdentifier: WKWebView] = [:]

    var isRunning: Bool { items.contains { $0.state == .running } }

    var overallProgress: Double? {
        let values = items.filter { $0.state == .running }.map { progress[$0.id] ?? 0 }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    // What was still running when Elio quit cannot be resumed.
    func restore(from url: URL) {
        listURL = url
        guard let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([DownloadItem].self, from: data) else { return }
        items = saved.map { item in
            var item = item
            if item.state == .running { item.state = .failed }
            return item
        }
    }

    func clear() {
        items.removeAll { $0.state != .running }
        save()
    }

    func adopt(_ download: WKDownload, from webView: WKWebView) {
        download.delegate = self
        holding[ObjectIdentifier(download)] = webView
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let destination = destination(for: suggestedFilename)
        begin(ObjectIdentifier(download), download: download, file: destination, source: download.originalRequest?.url)
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        finish(ObjectIdentifier(download))
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        fail(ObjectIdentifier(download))
    }

    func destination(for suggestedFilename: String) -> URL {
        let name = suggestedFilename.isEmpty ? "Téléchargement" : suggestedFilename
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var destination = folder.appending(path: name)
        var n = 2
        while FileManager.default.fileExists(atPath: destination.path) || items.contains(where: { $0.state == .running && $0.file == destination }) {
            destination = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return destination
    }

    func begin(_ key: ObjectIdentifier, download: WKDownload?, file: URL, source: URL?) {
        let item = DownloadItem(name: file.lastPathComponent, file: file, source: source, date: .now, state: .running)
        running[key] = (item.id, download)
        items.insert(item, at: 0)
        trim()
        save()
        watchProgress()
    }

    func finish(_ key: ObjectIdentifier) {
        guard let item = end(key, as: .done) else { return }
        onEvent?("Téléchargé : \(item.name)", item.file)
    }

    func fail(_ key: ObjectIdentifier) {
        let name = end(key, as: .failed)?.name ?? "le fichier"
        onEvent?("Échec du téléchargement de \(name)", nil)
    }

    private func end(_ key: ObjectIdentifier, as state: DownloadItem.State) -> DownloadItem? {
        holding[key] = nil
        guard let id = running.removeValue(forKey: key)?.id, let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        items[i].state = state
        progress[id] = nil
        save()
        return items[i]
    }

    // Running downloads are never dropped to make room.
    private func trim() {
        while items.count > Self.kept, let last = items.lastIndex(where: { $0.state != .running }) {
            items.remove(at: last)
        }
    }

    private func watchProgress() {
        guard !watching else { return }
        watching = true
        Task { [weak self] in
            while let self, !self.running.isEmpty {
                for (id, download) in self.running.values {
                    if let download { self.progress[id] = download.progress.fractionCompleted }
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            self?.watching = false
        }
    }

    private func save() {
        guard let listURL else { return }
        let items = items
        Self.writes.async {
            guard let data = try? JSONEncoder().encode(items) else { return }
            try? data.write(to: listURL, options: .atomic)
        }
    }
}
