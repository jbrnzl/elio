import WebKit

extension WKPreferences {
    static let textRecognitionInVideos = "TextRecognitionInVideosEnabled"

    private static func feature(_ key: String) -> NSObject? {
        let list = NSSelectorFromString("_features")
        guard responds(to: list), let all = perform(list)?.takeUnretainedValue() as? [NSObject] else { return nil }
        return all.first { $0.value(forKey: "key") as? String == key }
    }

    func setFeature(_ key: String, enabled: Bool) {
        let setter = NSSelectorFromString("_setEnabled:forFeature:")
        guard responds(to: setter), let feature = Self.feature(key) else { return }
        typealias Set = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
        unsafeBitCast(method(for: setter), to: Set.self)(self, setter, enabled, feature)
    }

    func isFeatureEnabled(_ key: String) -> Bool? {
        let getter = NSSelectorFromString("_isEnabledForFeature:")
        guard responds(to: getter), let feature = Self.feature(key) else { return nil }
        typealias Get = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        return unsafeBitCast(method(for: getter), to: Get.self)(self, getter, feature)
    }
}
