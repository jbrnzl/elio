import Foundation

// Some players refuse to go on when their ad fails to load, and take it for an ad blocker.
// The filter lists hand them a silent clip instead; WebKit's rules cannot, so this script swaps the address before it loads.
enum SilentAds {
    struct Ad {
        let site: String
        let pattern: String
    }

    // The `$media,rewrite=abp-resource:blank-mp3` rules of Liste FR.
    static let all = [
        Ad(site: "tf1.fr", pattern: #"^https?://([^/]+\.)?delivery\.tf1\.fr/pub"#),
        Ad(site: "tf1.fr", pattern: #"^https?://([^/]+\.)?dnl-adv-ssl\.tf1\.fr([/:?=&]|$)"#),
        Ad(site: "tf1.fr", pattern: #"^https?://([^/]+\.)?slpubmedias\.tf1\.fr([/:?=&]|$)"#),
        Ad(site: "6play.fr", pattern: #"^https?://([^/]+\.)?static\.6cloud\.fr/.*\.mp4"#),
        Ad(site: "6play.fr", pattern: #"^https?://([^/]+\.)?vod\.6cloud\.fr/pub/.*\.mp4"#),
    ]

    // Requests a page makes to see whether an ad blocker is there: they answer empty instead of failing.
    static let baits = [
        Ad(site: "tf1.fr", pattern: #"^https?://([^/]+\.)?adsafeprotected\.com/"#),
        Ad(site: "tf1.fr", pattern: #"^https?://adproxy\.tf1\.fr/"#),
    ]

    static let silence = "data:audio/mpeg;base64,SUQzBAAAAAAAIlRTU0UAAAAOAAADTGF2ZjYxLjcuMTAwAAAAAAAAAAAAAAD/83DAAAAAAAAAAAAASW5mbwAAAA8AAAAGAAABUwCdnZ2dnZ2dnZ2dnZ2dnZ2dsbGxsbGxsbGxsbGxsbGxsbHFxcXFxcXFxcXFxcXFxcXF2NjY2NjY2NjY2NjY2NjY2Njs7Ozs7Ozs7Ozs7Ozs7Ozs7P////////////////////8AAAAATGF2YzYxLjE5AAAAAAAAAAAAAAAAJAKjAAAAAAAAAVPHdClOAAAAAAAAAAAAAAAAAP/zEMQAAAADSAAAAABMQU1FMy4xMDBVVVVV//MSxA0AAANIAAAAAFVVVVVVVVVVVVVVVVVV//MQxBsAAANIAAAAAFVVVVVVVVVVVVVVVVX/8xDEKAAAA0gAAAAAVVVVVVVVVVVVVVVVVf/zEMQ1AAADSAAAAABVVVVVVVVVVVVVVVVV//MQxEIAAANIAAAAAFVVVVVVVVVVVVVVVVU="

    static func script(skipping allowed: (String) -> Bool) -> String? {
        func table(_ list: [Ad]) -> String {
            list.filter { !allowed($0.site) }.map { "[\(quoted($0.site)), new RegExp(\(quoted($0.pattern)))]" }.joined(separator: ", ")
        }
        let (ads, baits) = (table(all), table(Self.baits))
        guard !ads.isEmpty || !baits.isEmpty else { return nil }
        return """
        (() => {
          const host = location.hostname;
          const here = list => list.filter(([site]) => host === site || host.endsWith('.' + site)).map(([, re]) => re);
          const ads = here([\(ads)]), baits = here([\(baits)]);
          if (!ads.length && !baits.length) return;
          const fetch = window.fetch;
          window.fetch = function (input) {
            const url = String(input && input.url || input);
            return baits.some(re => re.test(url)) ? Promise.resolve(new Response('', { status: 200 })) : fetch.apply(this, arguments);
          };
          const swap = value => {
            try { return ads.some(re => re.test(new URL(String(value), location.href).href)) ? '\(silence)' : value; } catch { return value; }
          };
          for (const type of [HTMLMediaElement, HTMLSourceElement]) {
            const src = Object.getOwnPropertyDescriptor(type.prototype, 'src');
            Object.defineProperty(type.prototype, 'src', { ...src, set(value) { src.set.call(this, swap(value)); } });
          }
          const setAttribute = Element.prototype.setAttribute;
          Element.prototype.setAttribute = function (name, value) {
            const media = this instanceof HTMLMediaElement || this instanceof HTMLSourceElement;
            return setAttribute.call(this, name, media && String(name).toLowerCase() === 'src' ? swap(value) : value);
          };
        })();
        """
    }

    private static func quoted(_ text: String) -> String {
        String(data: try! JSONEncoder().encode(text), encoding: .utf8)!
    }
}
