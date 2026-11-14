import Foundation
import Testing
@testable import Elio

struct DiagnosticsTests {
    private func report(_ name: String, bundleID: String, at date: Date, in folder: URL) throws {
        let header = #"{"app_name":"Elio","app_version":"0.24","bundleID":"\#(bundleID)","bug_type":"309"}"#
        let url = folder.appending(path: name)
        try (header + "\n{\n  \"faultingThread\" : 0\n}\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    @Test func countsOnlyThisBundlesReportsSinceTheLastLaunch() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let lastLaunch = Date.now.addingTimeInterval(-3600)

        try report("Elio-old.ips", bundleID: "fr.johann.elio", at: lastLaunch.addingTimeInterval(-60), in: folder)
        try report("Elio-testcopy.ips", bundleID: "fr.johann.elio.yttest", at: lastLaunch.addingTimeInterval(120), in: folder)
        #expect(Diagnostics.latestReport(in: folder, since: lastLaunch, bundleID: "fr.johann.elio") == nil)

        try report("Elio-own.ips", bundleID: "fr.johann.elio", at: lastLaunch.addingTimeInterval(60), in: folder)
        #expect(Diagnostics.latestReport(in: folder, since: lastLaunch, bundleID: "fr.johann.elio")?.lastPathComponent == "Elio-own.ips")
        #expect(Diagnostics.latestReport(in: folder, since: lastLaunch, bundleID: "fr.johann.elio.yttest")?.lastPathComponent == "Elio-testcopy.ips")
    }
}
