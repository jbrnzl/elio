import Foundation
import Testing
@testable import Elio

struct FilterConverterTests {
    private func rules(_ lines: String...) -> [[String: Any]] {
        FilterConverter.chunks(from: [lines.joined(separator: "\n")]).flatMap { chunk in
            (try? JSONSerialization.jsonObject(with: Data(chunk.json.utf8)) as? [[String: Any]]) ?? []
        }
    }

    private func trigger(_ rule: [String: Any]) -> [String: Any] { rule["trigger"] as? [String: Any] ?? [:] }
    private func action(_ rule: [String: Any]) -> [String: Any] { rule["action"] as? [String: Any] ?? [:] }

    @Test func hostAnchor() {
        let rule = rules("||ads.example.com^")[0]
        #expect(trigger(rule)["url-filter"] as? String == "^[^:]+://+([^:/]+\\.)?ads\\.example\\.com[/:?=&]")
        #expect(trigger(rule)["resource-type"] == nil)
        #expect(action(rule)["type"] as? String == "block")
    }

    @Test func unanchoredPatternSparesTopDocuments() {
        let types = trigger(rules("/banner/*/ad.")[0])["resource-type"] as? [String] ?? []
        #expect(!types.contains("document"))
        #expect(trigger(rules("/banner/*/ad.")[0])["url-filter"] as? String == "/banner/.*/ad\\.")
    }

    @Test func options() {
        let rule = trigger(rules("||t.com^$script,third-party,domain=a.com|b.com")[0])
        #expect(rule["resource-type"] as? [String] == ["script"])
        #expect(rule["load-type"] as? [String] == ["third-party"])
        #expect(rule["if-domain"] as? [String] == ["*a.com", "*b.com"])
        #expect(trigger(rules("||t.com^$domain=~a.com")[0])["unless-domain"] as? [String] == ["*a.com"])
    }

    @Test func subdocumentIsAChildFrame() {
        let rule = trigger(rules("||frames.com^$subdocument")[0])
        #expect(rule["resource-type"] as? [String] == ["document"])
        #expect(rule["load-context"] as? [String] == ["child-frame"])
    }

    @Test func unsupportedRulesAreSkipped() {
        #expect(rules("||x.com^$redirect=noop.js", "||x.com^$csp=script-src", "example.com##+js(set-constant, a, 1)",
                      "example.com#?#div:has-text(Ad)", "/ad[0-9]{2}/", "||x.com^$removeparam=utm").isEmpty)
    }

    @Test func exceptionsComeAfterBlocks() {
        let all = rules("@@||good.com^", "||good.com^")
        #expect(all.map { action($0)["type"] as? String } == ["block", "ignore-previous-rules"])
    }

    @Test func importantComesAfterExceptions() {
        let all = rules("||a.com^$important", "@@||a.com^", "||b.com^")
        #expect(all.map { action($0)["type"] as? String } == ["block", "ignore-previous-rules", "block"])
    }

    @Test func badfilterRemovesItsRule() {
        #expect(rules("||a.com^$third-party", "||a.com^$third-party,badfilter").isEmpty)
    }

    @Test func documentExceptionAllowsTheWholeSite() {
        let chunks = FilterConverter.chunks(from: ["||a.com^\n@@||site.fr^$document"])
        #expect(chunks.map(\.id) == ["net-0", "css-0"])
        #expect(chunks.allSatisfy { $0.json.hasSuffix("{\"trigger\":{\"url-filter\":\".*\",\"if-domain\":[\"*site.fr\"]},\"action\":{\"type\":\"ignore-previous-rules\"}}]") })
    }

    @Test func cosmetic() {
        let all = rules("##.ad-banner", "example.com,~sub.example.com##.promo", "~lemonde.fr##.pub", "##.kept", "lemonde.fr#@#.kept")
        let css = all.filter { action($0)["type"] as? String == "css-display-none" }
        let generic = css.first { action($0)["selector"] as? String == ".ad-banner" }
        #expect(generic.map(trigger)?["url-filter"] as? String == ".*")
        #expect(css.first { action($0)["selector"] as? String == ".promo" }.map(trigger)?["if-domain"] as? [String] == ["*example.com"])
        #expect(css.first { action($0)["selector"] as? String == ".pub" }.map(trigger)?["unless-domain"] as? [String] == ["*lemonde.fr"])
        #expect(css.first { action($0)["selector"] as? String == ".kept" }.map(trigger)?["unless-domain"] as? [String] == ["*lemonde.fr"])
    }

    @Test func cookieListIsBundled() {
        let list = FilterList.all.first { $0.id == "easylist-cookie" }
        #expect(list?.bundled == true)
        #expect(list?.url.host() == "secure.fanboy.co.nz")
    }

    @Test func cookieBannerRules() {
        let all = rules(
            "||privacy-center.org^$third-party",
            "@@||sdk.privacy-center.org^$script,domain=leboncoin.fr",
            "###didomi-host",
            "hd.se###didomi-popup",
            "daily.dev#?#.bottom-0.fixed:has-text(This site uses cookies)"
        )
        let block = all.firstIndex { action($0)["type"] as? String == "block" }
        let allow = all.firstIndex { action($0)["type"] as? String == "ignore-previous-rules" }
        #expect(block != nil && allow != nil && block! < allow!)
        #expect(all.first.map(trigger)?["load-type"] as? [String] == ["third-party"])
        #expect(allow.map { trigger(all[$0])["if-domain"] as? [String] } == ["*leboncoin.fr"])
        let css = all.filter { action($0)["type"] as? String == "css-display-none" }
        #expect(css.map { action($0)["selector"] as? String } == ["#didomi-host", "#didomi-popup"])
        #expect(trigger(css[1])["if-domain"] as? [String] == ["*hd.se"])
    }

    @Test func genericUnhideDropsTheSelector() {
        #expect(rules("##.gone", "#@#.gone").isEmpty)
    }

    @Test func chunksStayUnderTheWebKitLimit() {
        let lines = (0..<120_000).map { "||host\($0).com^" }.joined(separator: "\n")
        let chunks = FilterConverter.chunks(from: [lines])
        #expect(chunks.count == 3)
        #expect(chunks.allSatisfy { $0.json.components(separatedBy: "{\"trigger\"").count - 1 <= 150_000 })
    }

    @Test func allowRuleIsAppendedLast() {
        let json = FilterConverter.appending(FilterConverter.allowRule(for: ["b.fr", "a.fr"]), to: "[{\"x\":1}]")
        #expect(json == "[{\"x\":1},{\"trigger\":{\"url-filter\":\".*\",\"if-domain\":[\"*a.fr\",\"*b.fr\"]},\"action\":{\"type\":\"ignore-previous-rules\"}}]")
    }
}
