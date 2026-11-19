import AppKit
import WebKit

// The print dialog for a page, as a sheet on its window.
@MainActor
final class PagePrinter: NSObject {
    private static var running: Set<PagePrinter> = []
    private let done: () -> Void

    private init(_ done: @escaping () -> Void) { self.done = done }

    // `frame`: the frame that called print(), as WebKit hands it over; nil prints the page.
    static func run(_ webView: WKWebView, frame: Any? = nil, then done: @escaping () -> Void = {}) {
        guard let window = webView.window, let info = NSPrintInfo.shared.copy() as? NSPrintInfo else { return done() }
        let forFrame = NSSelectorFromString("_printOperationWithPrintInfo:forFrame:")
        let operation = frame.flatMap { frame in
            webView.responds(to: forFrame) ? webView.perform(forFrame, with: info, with: frame)?.takeUnretainedValue() as? NSPrintOperation : nil
        } ?? webView.printOperation(with: info)
        // Without a frame of its own the operation's view prints nothing.
        operation.view?.frame = webView.bounds
        let printer = PagePrinter(done)
        running.insert(printer)
        operation.runModal(for: window, delegate: printer, didRun: #selector(finished(_:success:contextInfo:)), contextInfo: nil)
    }

    @objc private func finished(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        Self.running.remove(self)
        done()
    }
}
