import AppKit

// Opened straight from the disk image or from Downloads, Trame offers to install itself: it copies
// itself into Applications, ejects the disk image and opens again from there.
@MainActor
enum AppMover {
    // Lets a test install somewhere harmless instead of the real Applications folder.
    private static let testFolder = ProcessInfo.processInfo.environment["TRAME_INSTALL_DIR"]

    private(set) static var isPrompting = false
    private static var afterPrompt: [() -> Void] = []

    // Work that must wait until the install question is answered, like showing the window.
    static func whenSettled(_ work: @escaping () -> Void) {
        if isPrompting { afterPrompt.append(work) } else { work() }
    }

    private static var applications: URL {
        testFolder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? URL(fileURLWithPath: "/Applications", isDirectory: true)
    }

    static func offerIfNeeded() {
        guard AppFolder.updatesEnabled || testFolder != nil else { return }
        let bundle = Bundle.main.bundleURL.standardizedFileURL
        let folder = bundle.deletingLastPathComponent().path
        let userApplications = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications").path
        guard folder != applications.standardizedFileURL.path, folder != userApplications else { return }

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Installer Trame dans Applications ?"
        alert.informativeText = "Trame s’y copie, range l’image disque et se rouvre toute seule. Tu n’as rien d’autre à faire."
        alert.addButton(withTitle: "Installer")
        alert.addButton(withTitle: "Pas maintenant")
        isPrompting = true
        let answer = alert.runModal()
        isPrompting = false
        if answer == .alertFirstButtonReturn { install(bundle) }
        afterPrompt.forEach { $0() }
        afterPrompt = []
    }

    private static func install(_ bundle: URL) {
        let files = FileManager.default
        let destination = applications.appending(path: bundle.lastPathComponent)
        do {
            if files.fileExists(atPath: destination.path) {
                try files.trashItem(at: destination, resultingItemURL: nil)
            }
            try files.copyItem(at: bundle, to: destination)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Trame n’a pas pu s’installer"
            alert.informativeText = "Glisse l’icône de Trame dans le dossier Applications, puis ouvre-la depuis là."
            alert.runModal()
            return
        }

        // Once this copy has quit: eject the disk image (or trash the downloaded copy), then open the installed one.
        let source = bundle.path
        var cleanup = ""
        if source.hasPrefix("/Volumes/"), let volume = source.split(separator: "/").dropFirst().first {
            cleanup = "/usr/bin/hdiutil detach -quiet \(quoted("/Volumes/\(volume)")) || true"
        } else {
            cleanup = "/bin/mv \(quoted(source)) \(quoted(files.homeDirectoryForCurrentUser.appending(path: ".Trash").path)) || true"
        }
        let script = """
        while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.2; done
        \(cleanup)
        /usr/bin/open \(quoted(destination.path))
        """
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", script]
        try? task.run()
        exit(0)
    }

    private static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
