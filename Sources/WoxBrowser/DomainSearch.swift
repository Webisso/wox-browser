import Foundation
import Observation

/// Bir adın hangi uzantılarda boş olduğunu alan adı kayıtlarının kendisine sorar; anahtar ya da hesap gerekmez.
/// Çoğu uzantı RDAP ile, RDAP'ı olmayanlar WHOIS ile bakılır. Kesin cevap gelmezse "boş" denmez.
@Observable
final class DomainSearch {
    enum Status: Equatable, Sendable { case checking, free, taken, unknown }

    static let main = ["com", "com.tr", "net", "org", "io", "ai", "app", "dev", "co", "me", "tr", "net.tr"]
    static let others = ["xyz", "info", "biz", "tech", "online", "store", "shop", "site", "cloud", "pro", "tv", "gg", "sh", "so", "to", "us", "eu", "de", "co.uk", "nl", "fr", "club",
                         "live", "blog", "design", "studio", "agency", "digital", "software", "tools", "games", "media", "network", "page", "wiki", "world", "one"]

    /// RDAP'ı olmayan uzantıların WHOIS sunucuları.
    private static let whoisServers = [
        "tr": "whois.trabis.gov.tr", "io": "whois.nic.io", "co": "whois.registry.co", "me": "whois.nic.me", "sh": "whois.nic.sh",
        "so": "whois.nic.so", "gg": "whois.gg", "us": "whois.nic.us", "de": "whois.denic.de", "eu": "whois.eu",
    ]

    private(set) var name = ""
    /// Yazılan uzantı bizim listede yoksa başa eklenir.
    private(set) var extra: String?
    private(set) var statuses: [String: Status] = [:]
    @ObservationIgnored private var asked: [String: Date] = [:]
    @ObservationIgnored private var bases: [String: URL] = [:]
    @ObservationIgnored private let check: ((String) async -> Status)?

    init(check: ((String) async -> Status)? = nil) { self.check = check }

    var mainDomains: [String] { name.isEmpty ? [] : ([extra].compactMap(\.self) + Self.main).map { "\(name).\($0)" } }
    var otherDomains: [String] { name.isEmpty ? [] : Self.others.filter { $0 != extra }.map { "\(name).\($0)" } }
    /// Ad doluysa işe yarayabilecek .com'lar.
    var similar: [String] {
        guard !name.isEmpty, name.count <= 55 else { return [] }
        return ["get\(name)", "my\(name)", "try\(name)", "use\(name)", "\(name)app", "\(name)hq", "\(name)online", "\(name)tr"].map { "\($0).com" }
    }

    /// "Çiçek Dükkânı" → ("cicekdukkani", nil), "www.ornek.com.tr" → ("ornek", "com.tr")
    static func split(_ text: String) -> (name: String, suffix: String?)? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(with: Locale(identifier: "tr")).replacing("ı", with: "i")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en"))
        if let r = t.firstRange(of: "://") { t = String(t[r.upperBound...]) }
        t = String(t.prefix { !"/?#:".contains($0) }).replacing("www.", with: "", maxReplacements: 1).filter { !$0.isWhitespace }
        let parts = t.split(separator: ".", maxSplits: 1).map(String.init)
        guard let name = parts.first, name.wholeMatch(of: /[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?/) != nil else { return nil }
        let suffix = parts.dropFirst().first.flatMap { $0.wholeMatch(of: /[a-z]{2,}(\.[a-z]{2,})?/) == nil ? nil : $0 }
        return (name, suffix)
    }

    /// Yazılan metin bir ada benzemiyorsa `false`.
    @discardableResult
    func set(_ text: String) -> Bool {
        guard let (n, suffix) = Self.split(text) else { return false }
        name = n
        extra = suffix.flatMap { Self.main.contains($0) ? nil : $0 }
        return true
    }

    /// Listedekileri aynı anda sorar; sonuçlar geldikçe görünür. Son on dakikada bilinenler yeniden sorulmaz.
    func run(again: Bool = false, now: Date = .now) async {
        let list = (mainDomains + otherDomains + similar).filter { d in
            again || statuses[d] == nil || statuses[d] == .unknown || now.timeIntervalSince(asked[d] ?? .distantPast) > 600
        }
        for d in list where statuses[d] == nil || statuses[d] == .unknown { statuses[d] = .checking }
        if check == nil { await loadBases() }
        await withTaskGroup(of: (String, Status).self) { group in
            for d in list { group.addTask { (d, await self.askTwice(d)) } }
            for await (d, s) in group {
                // Yazmaya devam edilince yarıda kalan sorgu "bakılamadı" sayılmasın.
                if Task.isCancelled { if statuses[d] == .checking { statuses[d] = nil } } else { statuses[d] = s; asked[d] = now }
            }
        }
    }

    /// Sunucular aynı anda gelen soruları bazen geri çevirir; cevapsız kalan bir kez daha sorulur.
    private func askTwice(_ domain: String) async -> Status {
        let first = await ask(domain)
        guard first == .unknown, check == nil, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return first }
        return await ask(domain)
    }

    private func ask(_ domain: String) async -> Status {
        if let check { return await check(domain) }
        let tld = String(domain.split(separator: ".").last ?? "")
        if let base = bases[tld] {
            guard let (data, r) = try? await DomainLookup.fetch(base.appending(path: "domain/\(domain)"), timeout: 10, accept: "application/rdap+json") else { return .unknown }
            return Self.status(code: r.statusCode, data)
        }
        guard let server = Self.whoisServers[tld] else { return .unknown }
        // WHOIS sunucuları sık soranı engelliyor; ad sunucusu olan alan adı zaten doludur.
        if let dns = try? await DomainLookup.run("dig", ["+short", "+time=2", "+tries=1", domain, "NS"], timeout: 5), dns.contains(/(?m)^[a-z0-9.-]+\.$/) { return .taken }
        guard !Task.isCancelled, let text = try? await DomainLookup.run("whois", ["-h", server, domain], timeout: 10) else { return .unknown }
        return Self.status(whois: text)
    }

    static func status(code: Int, _ data: Data) -> Status {
        if code == 404 { return .free }
        guard code == 200, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], json["objectClassName"] as? String == "domain" else { return .unknown }
        return .taken
    }

    static func status(whois text: String) -> Status {
        if text.contains(/(?im)^\s*(no match|not found|no data found|domain not found)|domain not found|no object found|^\s*status:\s*(free|available)\s*$/) { return .free }
        if text.contains(/(?im)^\W*(registrar|registrant|name servers?|nserver|domain servers|creation date|created on|domain status|status)\b/) { return .taken }
        return .unknown
    }

    /// Hangi uzantıya nereden sorulacağının resmî listesi (IANA).
    private func loadBases() async {
        struct List: Decodable { let services: [[[String]]] }
        guard bases.isEmpty, let (data, _) = try? await DomainLookup.fetch(URL(string: "https://data.iana.org/rdap/dns.json")!),
              let list = try? JSONDecoder().decode(List.self, from: data) else { return }
        for s in list.services where s.count == 2 {
            guard let url = s[1].first(where: { $0.hasPrefix("https://") }).flatMap(URL.init) else { continue }
            for tld in s[0] { bases[tld] = url }
        }
    }

    /// Fiyat ve satın alma için.
    static func buyURL(_ text: String) -> URL {
        var c = URLComponents(string: "https://instantdomainsearch.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: text)]
        return c.url!
    }
}
