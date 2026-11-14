import Foundation

enum Diagnostics {
    // The crash report macOS wrote for Elio since the previous launch, boiled down to what explains the crash.
    static func crashSinceLastLaunch() -> String? {
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: "lastLaunch") as? Date
        defaults.set(Date.now, forKey: "lastLaunch")
        guard let last, let bundleID = Bundle.main.bundleIdentifier else { return nil }
        let folder = URL.libraryDirectory.appending(path: "Logs/DiagnosticReports")
        let latest = latestReport(in: folder, since: last, bundleID: bundleID)
        guard let latest, let text = try? String(contentsOf: latest, encoding: .utf8) else { return nil }
        return summary(of: text)
    }

    // Elio Bêta and test copies write Elio-*.ips too: only this bundle's own reports count.
    static func latestReport(in folder: URL, since last: Date, bundleID: String) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("Elio-") && $0.pathExtension == "ips" }
            .compactMap { url in
                (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (url, $0) }
            }
            .filter { $0.1 > last && Self.bundleID(of: $0.0) == bundleID }
            .max { $0.1 < $1.1 }?.0
    }

    private static func bundleID(of report: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: report) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096),
              let line = data.split(separator: UInt8(ascii: "\n"), maxSplits: 1).first,
              let header = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        return header["bundleID"] as? String
    }

    // Keeps the exception, the stop message and the crashed thread's frames; leaves out paths and machine details.
    static func summary(of report: String) -> String {
        let parts = report.split(separator: "\n", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let header = try? JSONSerialization.jsonObject(with: Data(parts[0].utf8)) as? [String: Any],
              let body = try? JSONSerialization.jsonObject(with: Data(parts[1].utf8)) as? [String: Any] else {
            return "Rapport de plantage illisible."
        }
        var lines = ["Plantage d’Elio \(header["app_version"] as? String ?? "") · \(header["os_version"] as? String ?? "")"]
        if let exception = body["exception"] as? [String: Any] {
            lines.append("Exception : " + ["type", "signal", "subtype"].compactMap { exception[$0] as? String }.joined(separator: " "))
        }
        if let indicator = (body["termination"] as? [String: Any])?["indicator"] as? String {
            lines.append("Arrêt : \(indicator)")
        }
        if let messages = body["asi"] as? [String: [String]] {
            lines += messages.values.flatMap { $0 }
        }
        let images = body["usedImages"] as? [[String: Any]] ?? []
        let faulting = body["faultingThread"] as? Int ?? 0
        if let threads = body["threads"] as? [[String: Any]], threads.indices.contains(faulting),
           let frames = threads[faulting]["frames"] as? [[String: Any]] {
            lines.append("Thread \(faulting) :")
            for (i, frame) in frames.prefix(40).enumerated() {
                let image = (frame["imageIndex"] as? Int).flatMap { images.indices.contains($0) ? images[$0]["name"] as? String : nil } ?? "?"
                let symbol = frame["symbol"] as? String ?? "+\(frame["imageOffset"] ?? "?")"
                lines.append("\(i)  \(image)  \(symbol)")
            }
        }
        return String(lines.joined(separator: "\n").prefix(20000))
    }
}
