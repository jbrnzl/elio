import Testing
import WebKit
@testable import Elio

@MainActor
struct VideoTextRecognitionTests {
    @Test func webKitStillHasTheFeature() {
        #expect(WKPreferences().isFeatureEnabled(WKPreferences.textRecognitionInVideos) == true)
    }

    @Test func pagesNeverRecognizeTextInAPausedVideo() {
        let store = Store(library: Library(private: ()), live: false)
        let configuration = store.configuration(for: nil)
        #expect(configuration.preferences.isFeatureEnabled(WKPreferences.textRecognitionInVideos) == false)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        #expect(webView.configuration.preferences.isFeatureEnabled(WKPreferences.textRecognitionInVideos) == false)
    }
}
