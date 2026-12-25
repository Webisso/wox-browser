import Foundation
import Observation

/// Bir alan adının DNS, yönlendirme ve WHOIS bilgisi. Yalnızca o bölüm açılınca sorulur, sonuç pencere açık kaldıkça saklanır.
@Observable
final class DomainLookup {
    enum Section: String, CaseIterable, Identifiable {
        case subdomains, dns, redirects, whois
        var id: Self { self }
        var title: String {
            switch self {
            case .subdomains: "Alt Alan Adları"
            case .dns: "DNS"
            case .redirects: "Yönlendirme"
            case .whois: "WHOIS"
            }
        }
        var symbol: String {
            switch self {
            case .subdomains: "list.bullet.indent"
            case .dns: "network"
            case .redirects: "arrow.triangle.turn.up.right.diamond"
            case .whois: "person.text.rectangle"
            }
        }
    }

    enum Answer<T> { case loading, ready(T), failed(String) }

    let domain: String
    var section = Section.subdomains
    let subdomains: SubdomainFinder
    @ObservationIgnored private var searchedSubdomains = false
    private(set) var dns: Answer<[DNSRecord]>?
    private(set) var redirects: Answer<[Hop]>?
    private(set) var whois: Answer<Whois>?

    init(domain: String) {
        self.domain = domain
        subdomains = SubdomainFinder(root: Self.registered(domain))
    }

    func load(_ section: Section, again: Bool = false) async {
        switch section {
        case .subdomains:
            guard again || !searchedSubdomains, !Self.isIP(domain) else { return }
            searchedSubdomains = true
            await subdomains.search()
        case .dns:
            guard again || dns == nil else { return }
            dns = .loading
            dns = await Self.answer { try await DNSRecord.query(self.domain) }
        case .redirects:
            guard again || redirects == nil else { return }
            redirects = .loading
            redirects = await Self.answer { try await Hop.trace(self.domain) }
        case .whois:
            guard again || whois == nil else { return }
            whois = .loading
            whois = await Self.answer { try await Whois.query(self.domain) }
        }
    }

    private static func answer<T>(_ run: () async throws -> T) async -> Answer<T> {
        do { return .ready(try await run()) } catch let e as LookupError { return .failed(e.message) } catch { return .failed(error.localizedDescription) }
    }

    // MARK: Alan adı

    /// Yazılan metinden ya da adresten alan adını çıkarır. Komutlara verildiği için yalnızca alan adı karakterleri kabul edilir.
    static func domain(from text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let host = URL(string: t.contains("://") ? t : "https://\(t)")?.host(percentEncoded: false)?.lowercased() else { return nil }
        let clean = host.hasSuffix(".") ? String(host.dropLast()) : host
        guard clean.count <= 253, clean.contains("."), clean.wholeMatch(of: /[a-z0-9_]([a-z0-9._-]*[a-z0-9])?/) != nil, !clean.contains("..") else { return nil }
        return clean
    }

    static func isIP(_ d: String) -> Bool { d.wholeMatch(of: /\d+\.\d+\.\d+\.\d+/) != nil }

    /// "www.trt.net.tr" → "trt.net.tr"
    static func registered(_ domain: String) -> String {
        if isIP(domain) { return domain }
        let p = domain.split(separator: ".")
        let second: Set<Substring> = ["com", "co", "net", "org", "gov", "edu", "ac", "gen", "bel", "k12", "web", "info", "biz", "name", "tel", "av", "dr", "pol", "mil", "or", "ne", "go", "me", "ltd", "plc"]
        let count = p.count >= 3 && p[p.count - 1].count == 2 && second.contains(p[p.count - 2]) ? 3 : 2
        return p.suffix(count).joined(separator: ".")
    }

    struct LookupError: Error { let message: String }

    /// macOS'la gelen bir aracı çalıştırıp çıktısını verir.
    @concurrent nonisolated static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = 20) async throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/\(tool)")
        p.arguments = arguments
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let pid = p.processIdentifier, reader = out.fileHandleForReading
        let killer = Task { try await Task.sleep(for: .seconds(timeout)); kill(pid, SIGTERM) }
        // Beklerken Swift'in az sayıdaki iş parçacığını tutmasın; aynı anda onlarca sorgu olabiliyor.
        let data = await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: reader.readDataToEndOfFile()) }
        }
        // Çıktı kapandıysa iş bitmiştir. waitUntilExit burada çağrılmaz: iş parçacığı değiştiği için bitişi kaçırıp sonsuza dek bekleyebiliyor.
        killer.cancel()
        return String(decoding: data, as: UTF8.self)
    }

    /// Çerezsiz istek; program adını da göndermez.
    static func fetch(_ url: URL, timeout: TimeInterval = 15, accept: String? = nil) async throws -> (Data, HTTPURLResponse) {
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
        if let accept { r.setValue(accept, forHTTPHeaderField: "Accept") }
        let (data, response) = try await session.data(for: r)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    private static let session = URLSession(configuration: .ephemeral)
}

struct DNSRecord: Hashable {
    let name: String
    let ttl: Int
    let type: String
    let value: String

    static let types = ["A", "AAAA", "CNAME", "MX", "NS", "TXT", "SOA", "CAA", "PTR"]

    static func meaning(_ type: String) -> String {
        switch type {
        case "A": "Sitenin IPv4 adresi"
        case "AAAA": "Sitenin IPv6 adresi"
        case "CNAME": "Başka bir ada yönlendirme"
        case "MX": "E-postaları alan sunucular"
        case "NS": "Alan adını yöneten sunucular"
        case "TXT": "Doğrulama ve e-posta güvenliği notları"
        case "SOA": "Alan adının ana kaydı"
        case "CAA": "Sertifika verebilecek kurumlar"
        case "PTR": "IP adresinin adı"
        default: ""
        }
    }

    static func query(_ domain: String) async throws -> [DNSRecord] {
        let common = ["+noall", "+answer", "+time=3", "+tries=2"], root = DomainLookup.registered(domain)
        let text: String
        if DomainLookup.isIP(domain) {
            text = try await DomainLookup.run("dig", common + ["-x", domain])
        } else {
            async let main = DomainLookup.run("dig", common + [domain, "A", domain, "AAAA"] + ["MX", "NS", "TXT", "SOA"].flatMap { [root, $0] })
            // Bazı modemler CAA sorusunu cevapsız bırakıyor; ötekileri bekletmesin.
            async let caa = DomainLookup.run("dig", ["+noall", "+answer", "+time=2", "+tries=1", root, "CAA"])
            let extra = parse((try? await caa) ?? "").isEmpty ? "" : (try? await caa) ?? ""
            text = try await main + "\n" + extra
        }
        let records = parse(text)
        if records.isEmpty, text.contains(";; ") { throw DomainLookup.LookupError(message: "DNS sunucusuna ulaşılamadı. Bağlantını kontrol edip yeniden dene.") }
        return records
    }

    static func parse(_ text: String) -> [DNSRecord] {
        var seen = Set<[String]>()
        return text.split(separator: "\n").compactMap { line -> DNSRecord? in
            let p = line.split(maxSplits: 4, whereSeparator: \.isWhitespace)
            guard !line.hasPrefix(";"), p.count == 5, let ttl = Int(p[1]), p[2] == "IN" else { return nil }
            func plain(_ s: Substring) -> String { s.hasSuffix(".") && s.count > 1 ? String(s.dropLast()) : String(s) }
            let value = p[3] == "TXT" ? p[4].replacing("\" \"", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "\"")) : plain(p[4])
            let r = DNSRecord(name: plain(p[0]), ttl: ttl, type: String(p[3]), value: value)
            return seen.insert([r.name, r.type, r.value]).inserted ? r : nil
        }
    }
}

/// Site açılırken geçilen bir adres.
struct Hop: Hashable {
    let url: URL
    let status: Int
    let server: String?
    let hasHSTS: Bool

    var isRedirect: Bool { (300..<400).contains(status) }

    var meaning: String {
        switch status {
        case 200..<300: "Sayfa açıldı"
        case 301, 308: "Kalıcı yönlendirme"
        case 302, 303, 307: "Geçici yönlendirme"
        case 401, 403: "Erişim izni yok"
        case 404, 410: "Sayfa yok"
        case 429: "Çok fazla istek"
        case 500...: "Sunucu hatası"
        default: ""
        }
    }

    /// http ana sayfasından başlayıp her adımı izler; çerez göndermez.
    static func trace(_ domain: String) async throws -> [Hop] {
        let start = URL(string: "http://\(domain)/")!
        let text = try await DomainLookup.run("curl", ["-q", "-s", "-L", "--compressed", "--max-redirs", "10", "--proto", "=http,https", "--proto-redir", "=http,https",
                                                       "-m", "15", "-A", "Mozilla/5.0 (Macintosh)", "-o", "/dev/null", "-D", "-", start.absoluteString])
        let hops = parse(text, start: start)
        if hops.isEmpty { throw DomainLookup.LookupError(message: "\(domain) cevap vermedi.") }
        return hops
    }

    static func parse(_ text: String, start: URL) -> [Hop] {
        var hops: [Hop] = [], url = start
        for block in text.replacing("\r\n", with: "\n").components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n")
            guard let first = lines.first, first.hasPrefix("HTTP/"), let code = first.split(separator: " ").dropFirst().first.flatMap({ Int($0) }), code >= 200 else { continue }
            var headers: [String: String] = [:]
            for l in lines.dropFirst() {
                let p = l.split(separator: ":", maxSplits: 1)
                if p.count == 2 { headers[p[0].lowercased()] = p[1].trimmingCharacters(in: .whitespaces) }
            }
            let hop = Hop(url: url, status: code, server: headers["server"], hasHSTS: headers["strict-transport-security"] != nil)
            hops.append(hop)
            if hop.isRedirect, let next = headers["location"].flatMap({ URL(string: $0, relativeTo: url)?.absoluteURL }) { url = next }
        }
        return hops
    }
}

/// Alan adının kayıt bilgisi.
struct Whois {
    var domain: String
    var isRegistered = true
    var registrar: String?
    var owner: String?
    var created: String?
    var updated: String?
    var expires: String?
    var servers: [String] = []
    var status: [String] = []
    var raw = ""

    var isEmpty: Bool { registrar == nil && created == nil && expires == nil }

    static func query(_ domain: String) async throws -> Whois {
        let root = DomainLookup.registered(domain)
        let text = try await DomainLookup.run("whois", [root])
        var w = parse(text, domain: root)
        // Yeni uzantıların bir bölümü (.dev, .uk…) eski WHOIS yerine RDAP kullanıyor.
        if w.isRegistered, w.isEmpty, !DomainLookup.isIP(root), let rdap = try? await rdap(root) { w = rdap }
        if w.raw.isEmpty { throw DomainLookup.LookupError(message: "\(root) için kayıt bilgisi alınamadı.") }
        return w
    }

    static func parse(_ text: String, domain: String) -> Whois {
        var w = Whois(domain: domain)
        // İlk bölüm alan adını değil uzantıyı (.com gibi) anlatır.
        guard let start = text.firstRange(of: /(?m)^# whois\S+$/)?.lowerBound else { return w }
        let body = String(text[start...])
        w.raw = body.trimmingCharacters(in: .whitespacesAndNewlines)

        func values(_ keys: String) -> [String] {
            guard let r = try? Regex("(?im)^[ \\t]*(?:\(keys))[ .\\t]*:[ \\t]*(\\S.*?)[ \\t\\r]*$", as: (Substring, Substring).self) else { return [] }
            return body.matches(of: r).map { String($0.1) }
        }
        /// .tr kayıtlarındaki "** Başlık:" bölümünün satırları.
        func block(_ title: String) -> [String] {
            guard let r = body.range(of: "** \(title):") else { return [] }
            return body[r.upperBound...].components(separatedBy: "\n").dropFirst().prefix { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        w.registrar = values("Registrar|registrar name|sponsoring registrar").first
            ?? block("Registrar").first { $0.hasPrefix("Organization Name") }?.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces)
        w.owner = values("Registrant Organization|Registrant Name|Registrant|org-name|OrgName|descr").first ?? block("Registrant").first
        if let o = w.owner?.lowercased(), ["redacted", "privacy", "hidden", "not disclosed"].contains(where: o.contains) { w.owner = "Gizli" }
        w.created = values("Creation Date|Created on|Created|Registered on|Registration Date|Registered|RegDate").first.map(day)
        w.updated = values("Updated Date|Last updated|Last-update|Last-modified|Changed|Updated").first.map(day)
        w.expires = values("Registry Expiry Date|Registrar Registration Expiration Date|Expires on|Expiry Date|Expiration Date|Expires|paid-till").first.map(day)
        w.servers = unique((values("Name Servers?|nserver") + block("Domain Servers")).compactMap { $0.split(separator: " ").first?.lowercased() })
        w.status = unique(values("Domain Status").compactMap { $0.split(separator: " ").first.map(String.init) })
        if w.isEmpty, body.contains(/(?i)no match|not found|no data found|no entries found|not registered|is available|status:\s*free/) { w.isRegistered = false }
        return w
    }

    private static func rdap(_ domain: String) async throws -> Whois? {
        struct Bootstrap: Decodable { let services: [[[String]]] }
        let tld = domain.split(separator: ".").last.map(String.init) ?? ""
        let (list, _) = try await DomainLookup.fetch(URL(string: "https://data.iana.org/rdap/dns.json")!)
        guard let service = try JSONDecoder().decode(Bootstrap.self, from: list).services.first(where: { $0.first?.contains(tld) == true }),
              let base = service.last?.first(where: { $0.hasPrefix("https://") }), let url = URL(string: base)?.appending(path: "domain/\(domain)") else { return nil }
        let (data, response) = try await DomainLookup.fetch(url)
        if response.statusCode == 404 { return Whois(domain: domain, isRegistered: false, raw: "RDAP: kayıt yok") }
        return parseRDAP(data, domain: domain)
    }

    static func parseRDAP(_ data: Data, domain: String) -> Whois? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var w = Whois(domain: domain)
        for e in json["events"] as? [[String: Any]] ?? [] {
            guard let date = e["eventDate"] as? String else { continue }
            switch e["eventAction"] as? String {
            case "registration": w.created = day(date)
            case "expiration": w.expires = day(date)
            case "last changed": w.updated = day(date)
            default: break
            }
        }
        func name(_ role: String) -> String? {
            let e = (json["entities"] as? [[String: Any]])?.first { ($0["roles"] as? [String])?.contains(role) == true }
            let card = (e?["vcardArray"] as? [Any])?.last as? [[Any]]
            return (card?.first { $0.first as? String == "fn" }?.last as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        w.registrar = name("registrar")
        w.owner = name("registrant")
        w.servers = unique((json["nameservers"] as? [[String: Any]] ?? []).compactMap { ($0["ldhName"] as? String)?.lowercased() })
        w.status = json["status"] as? [String] ?? []
        w.raw = (try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return w
    }

    /// Bilinen biçimlerdeki tarihi Türkçe yazar; tanınmayanı olduğu gibi bırakır.
    static func day(_ text: String) -> String { date(text).map(DateText.day) ?? text }

    static func date(_ text: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        // Biçim önce kesin olarak tanınır; DateFormatter "1998-Sep-21"i "yyyy-MM-dd" ile yanlış okuyabiliyor.
        let formats: [(Regex<Substring>, String)] = [
            (/^\d{4}-\d{2}-\d{2}/, "yyyy-MM-dd"), (/^\d{4}-[A-Za-z]{3}-\d{2}/, "yyyy-MMM-dd"), (/^\d{2}-[A-Za-z]{3}-\d{4}/, "dd-MMM-yyyy"),
            (/^\d{4}\.\d{2}\.\d{2}/, "yyyy.MM.dd"), (/^\d{8}/, "yyyyMMdd"),
        ]
        guard let (match, format) = formats.lazy.compactMap({ r, f in text.firstMatch(of: r).map { (String($0.output), f) } }).first else { return nil }
        f.dateFormat = format
        return f.date(from: match)
    }

    private static func unique(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }
}
