import AppKit
import WebKit

@MainActor
final class DownloadManager: NSObject, WKDownloadDelegate {
    var onEvent: ((String, URL?) -> Void)?
    private var destinations: [ObjectIdentifier: URL] = [:]

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let name = suggestedFilename.isEmpty ? "Téléchargement" : suggestedFilename
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var destination = folder.appending(path: name)
        var n = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        destinations[ObjectIdentifier(download)] = destination
        onEvent?("Téléchargement de \(destination.lastPathComponent)…", nil)
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let destination = destinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        onEvent?("Téléchargé : \(destination.lastPathComponent)", destination)
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        let name = destinations.removeValue(forKey: ObjectIdentifier(download))?.lastPathComponent ?? "le fichier"
        onEvent?("Échec du téléchargement de \(name)", nil)
    }
}
