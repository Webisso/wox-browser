import Foundation
import WebKit

/// Reklam ve izleyici engelleme. Kurallar WebKit'in kendi engelleyicisine derlenir;
/// sayfa içeriği uygulamadan geçmez, bu yüzden hızı etkilemez.
final class ContentBlocker {
    private let settings: AppSettings
    private let controllers = NSHashTable<WKUserContentController>.weakObjects()
    private var list: WKContentRuleList?
    private var compiled: String?

    private let domains: [String]

    init(settings: AppSettings, domains: [String] = ContentBlocker.domains) {
        self.settings = settings
        self.domains = domains
    }

    func attach(_ controller: WKUserContentController) {
        controllers.add(controller)
        if let list { controller.add(list) }
    }

    /// Ayar değişince çağrılır. Kurallar aynıysa bir şey yapmaz.
    func refresh() async {
        let wanted = settings.values.blocksAds ? Self.rules(allowing: settings.values.adsAllowed, domains: domains) : nil
        guard wanted != compiled else { return }
        compiled = wanted
        var new: WKContentRuleList?
        if let wanted {
            do {
                new = try await WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: "wox-engelleyici", encodedContentRuleList: wanted)
            } catch {
                NSLog("Engelleme kuralları derlenemedi: \(error)")
                if compiled == wanted { compiled = nil }
                return
            }
        }
        guard compiled == wanted else { return }     // bu sırada ayar yine değişti
        for c in controllers.allObjects {
            if let list { c.remove(list) }
            if let new { c.add(new) }
        }
        list = new
    }

    /// İzin listesinde tutulan ad; "www." farkı yok sayılır.
    static func key(_ url: URL?) -> String? {
        guard ["http", "https"].contains(url?.scheme?.lowercased()), let host = url?.host()?.lowercased() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    static func isAllowed(_ url: URL?, in allowed: Set<String>) -> Bool {
        guard let host = key(url) else { return false }
        return allowed.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func rules(allowing allowed: Set<String>, domains: [String] = domains) -> String {
        var rules: [[String: Any]] = domains.map { d in
            ["trigger": ["url-filter": "^https?://([^/:]+\\.)?\(NSRegularExpression.escapedPattern(for: d))[:/]", "load-type": ["third-party"]],
             "action": ["type": "block"]]
        }
        rules += paths.map { ["trigger": ["url-filter": $0], "action": ["type": "block"]] }
        rules.append(["trigger": ["url-filter": ".*"],
                      "action": ["type": "css-display-none", "selector": selectors.joined(separator: ", ")]])
        if !allowed.isEmpty {
            rules.append(["trigger": ["url-filter": ".*", "if-domain": allowed.sorted().map { "*" + $0 }],
                          "action": ["type": "ignore-previous-rules"]])
        }
        let data = try! JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// Yalnızca başka bir sitenin içinden çağrıldığında engellenir; adresin kendisi açılabilir.
    static let domains = """
        doubleclick.net googlesyndication.com googleadservices.com google-analytics.com googletagmanager.com
        googletagservices.com adservice.google.com 2mdn.net admob.com app-measurement.com
        adnxs.com adsrvr.org rubiconproject.com pubmatic.com openx.net casalemedia.com indexww.com criteo.com criteo.net
        taboola.com outbrain.com revcontent.com mgid.com zergnet.com sharethrough.com triplelift.com 33across.com
        smartadserver.com adform.net adition.com yieldlab.net improvedigital.com sovrn.com lijit.com gumgum.com
        teads.tv spotxchange.com spotx.tv springserve.com tremorhub.com unrulymedia.com smaato.net inmobi.com
        media.net bidswitch.net contextweb.com districtm.io emxdgt.com sonobi.com undertone.com yieldmo.com
        amazon-adsystem.com adsafeprotected.com moatads.com doubleverify.com serving-sys.com flashtalking.com
        advertising.com adtechus.com adcolony.com applovin.com unityads.unity3d.com vungle.com
        popads.net popcash.net propellerads.com exoclick.com juicyads.com trafficjunky.net adsterra.com hilltopads.net
        a-ads.com buysellads.com carbonads.com carbonads.net adroll.com perfectaudience.com
        scorecardresearch.com quantserve.com quantcount.com comscore.com chartbeat.com chartbeat.net parsely.com
        hotjar.com hotjar.io mouseflow.com fullstory.com luckyorange.com crazyegg.com inspectlet.com clarity.ms
        mixpanel.com mxpnl.com amplitude.com segment.io heapanalytics.com kissmetrics.com
        statcounter.com histats.com clicky.com getclicky.com mc.yandex.ru an.yandex.ru gemius.pl
        bluekai.com krxd.net demdex.net everesttech.net omtrdc.net 2o7.net rlcdn.com agkn.com exelator.com
        eyeota.net crwdcntrl.net tapad.com bounceexchange.com bouncex.net mathtag.com turn.com simpli.fi
        id5-sync.com liadm.com adsymptotic.com zemanta.com dotomi.com
        ads-twitter.com analytics.twitter.com ads.linkedin.com px.ads.linkedin.com analytics.tiktok.com
        bat.bing.com ads.pinterest.com ct.pinterest.com tr.snapchat.com alb.reddit.com
        admatic.com.tr reklamstore.com medyanet.net adhood.com reklamport.com
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// Aynı alan adında yararlı içerik de sunan sitelerin yalnızca izleme dosyaları.
    static let paths = [
        "^https?://connect\\.facebook\\.net/.*/fbevents\\.js", "^https?://www\\.facebook\\.com/tr[/?]",
        "^https?://cdn\\.segment\\.com/analytics\\.js",
    ]

    /// Engellenen reklamın sayfada bıraktığı boş kutular.
    static let selectors = [
        "ins.adsbygoogle", "[id^=\"google_ads_iframe\"]", "[id^=\"div-gpt-ad\"]", "amp-ad",
        "[id^=\"taboola-\"]", ".OUTBRAIN", ".trc_related_container", "iframe[src*=\"doubleclick.net\"]",
    ]
}
