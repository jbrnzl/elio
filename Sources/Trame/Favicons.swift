import AppKit
import SwiftUI

// Site icons, fetched from the site itself (never from a third-party service) and cached on disk.
@MainActor
@Observable
final class Favicons {
    static let shared = Favicons()

    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var requested: Set<String> = []
    @ObservationIgnored private let folder = URL.applicationSupportDirectory.appending(path: "Trame/favicons", directoryHint: .isDirectory)

    func image(for url: URL?) -> NSImage? {
        guard let host = url?.host() else { return nil }
        if let image = images[host] { return image }
        if !requested.contains(host) {
            requested.insert(host)
            Task { await load(host) }
        }
        return nil
    }

    private func load(_ host: String) async {
        let file = folder.appending(path: "\(host).icon")
        if let image = NSImage(contentsOf: file), image.isValid {
            images[host] = image
            return
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for path in ["/favicon.ico", "/apple-touch-icon.png", "/favicon.png"] {
            guard let url = URL(string: "https://\(host)\(path)"),
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = NSImage(data: data), image.isValid else { continue }
            try? data.write(to: file)
            images[host] = image
            return
        }
    }
}

struct FaviconView: View {
    let url: URL?
    let title: String
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let image = Favicons.shared.image(for: url) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .clipShape(.rect(cornerRadius: size * 0.2))
            } else {
                RoundedRectangle(cornerRadius: size * 0.25)
                    .fill(.quaternary)
                    .overlay {
                        Text(String(title.prefix(1)).uppercased())
                            .font(.system(size: size * 0.6, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: size, height: size)
    }
}
