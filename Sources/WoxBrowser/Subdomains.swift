import AppKit
import SwiftUI

struct Subdomain: Identifiable, Equatable {
    enum State: Equatable {
        case checking, open([String])
        /// Artık böyle bir ad yok ya da IPv4 adresi yok.
        case closed
        /// DNS sunucusu cevap vermedi.
        case unanswered
    }

    let name: String
    var state = State.checking
    var id: String { name }

    var addresses: [String] { if case .open(let list) = state { list } else { [] } }
    var isCloudflare: Bool { addresses.contains(where: Cloudflare.contains) }
}

enum Cloudflare {
    /// https://www.cloudflare.com/ips-v4 (Aralık 2026)
    private static let ranges: [(base: UInt32, mask: UInt32)] = [
        "173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22", "141.101.64.0/18", "108.162.192.0/18", "190.93.240.0/20",
        "188.114.96.0/20", "197.234.240.0/22", "198.41.128.0/17", "162.158.0.0/15", "104.16.0.0/13", "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22",
    ].map { text in
        let p = text.split(separator: "/")
        let mask = UInt32.max << (32 - UInt32(p[1])!)
        return (number(String(p[0]))! & mask, mask)
    }

    static func contains(_ ip: String) -> Bool { number(ip).map { n in ranges.contains { n & $0.mask == $0.base } } ?? false }

    private static func number(_ ip: String) -> UInt32? {
        let p = ip.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        return p.count == 4 && !p.contains(nil) ? p.reduce(0) { $0 << 8 | UInt32($1!) } : nil
    }
}

/// Bir alan adının altındaki adları herkese açık kayıtlardan ve yaygın adları DNS'e sorarak bulur.
@Observable
final class SubdomainFinder {
    let root: String
    private(set) var items: [Subdomain] = []
    private(set) var isSearching = false
    private(set) var failedSources: [String] = []
    @ObservationIgnored private var positions: [String: Int] = [:]

    static let limit = 600
    static let guesses = """
    www mail webmail smtp imap mx ftp api app apps admin panel cpanel portal dev test staging beta demo blog shop store cdn static assets img media \
    video m mobile vpn remote ns1 ns2 intranet git gitlab jira wiki docs help support status forum news login auth sso id secure pay crm erp cloud \
    files download search data monitor grafana old new web autodiscover owa destek bayi
    """.split(separator: " ").map(String.init)

    init(root: String) { self.root = root }

    func search() async {
        guard !isSearching else { return }
        isSearching = true
        defer { isSearching = false }
        items = []; positions = [:]; failedSources = []
        let root = root
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.collect("HackerTarget") { try await Self.hackerTarget(root) } }
            group.addTask { await self.collect("Cert Spotter") { try await Self.certSpotter(root) } }
            group.addTask { await self.collect("crt.sh") { try await Self.crtSh(root) } }
            group.addTask { await self.guess() }
        }
    }

    private func collect(_ source: String, _ names: () async throws -> [String]) async {
        do {
            let new = Self.clean(try await names() + [root], root: root).filter { positions[$0] == nil }.prefix(max(0, Self.limit - items.count))
            for n in new { add(Subdomain(name: n)) }
            await Self.each(Array(new)) { name in
                let state = await Self.resolve(name)
                if let i = self.positions[name] { self.items[i].state = state }
            }
        } catch { failedSources.append(source) }
    }

    private func add(_ s: Subdomain) {
        guard positions[s.name] == nil else { return }
        positions[s.name] = items.count
        items.append(s)
    }

    private func guess() async {
        // Her ada cevap veren alan adlarında (joker DNS) tahminler bir şey anlatmaz.
        let random = "wox" + UUID().uuidString.prefix(8).lowercased()
        let wildcard: Set<String> = if case .open(let list) = await Self.resolve("\(random).\(root)") { Set(list) } else { [] }
        await Self.each(Self.guesses.map { "\($0).\(root)" }) { name in
            guard self.positions[name] == nil else { return }
            let state = await Self.resolve(name)
            if case .open(let list) = state, wildcard.isDisjoint(with: list) { self.add(Subdomain(name: name, state: state)) }
        }
    }

    /// Aynı anda en çok on iki iş.
    private static func each(_ names: [String], _ work: @escaping @MainActor @Sendable (String) async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for (i, name) in names.enumerated() {
                if i >= 12 { await group.next() }
                group.addTask { await work(name) }
            }
        }
    }

    // MARK: Kaynaklar

    /// Modemler aynı anda gelen onlarca DNS sorusunu cevapsız bırakabiliyor; önce HTTPS üzerinden sorulur.
    static func resolve(_ name: String) async -> Subdomain.State {
        if let (data, response) = try? await DomainLookup.fetch(URL(string: "https://cloudflare-dns.com/dns-query?name=\(name)&type=A")!, timeout: 6, accept: "application/dns-json"),
           response.statusCode == 200, let state = state(ofJSON: data) { return state }
        return state(of: (try? await DomainLookup.run("dig", ["+noall", "+answer", "+comments", "+time=2", "+tries=2", name, "A"])) ?? "")
    }

    static func state(ofJSON data: Data) -> Subdomain.State? {
        struct Reply: Decodable {
            struct Record: Decodable { let type: Int; let data: String }
            let Status: Int
            let Answer: [Record]?
        }
        guard let r = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        let list = (r.Answer ?? []).filter { $0.type == 1 }.map(\.data)
        // 0: cevap var, 3: böyle bir ad yok; ötekiler sunucu hatasıdır.
        return !list.isEmpty ? .open(list) : r.Status == 0 || r.Status == 3 ? .closed : nil
    }

    static func state(of answer: String) -> Subdomain.State {
        let list = DNSRecord.parse(answer).filter { $0.type == "A" }.map(\.value)
        if !list.isEmpty { return .open(list) }
        return answer.contains("status: NXDOMAIN") || answer.contains("status: NOERROR") ? .closed : .unanswered
    }

    /// Yalnızca bu alan adına ait geçerli adlar; "*." atılır.
    static func clean(_ names: [String], root: String) -> [String] {
        var seen = Set<String>()
        return names.compactMap { raw in
            var n = raw.trimmingCharacters(in: .whitespaces).lowercased()
            if n.hasPrefix("*.") { n.removeFirst(2) }
            guard n == root || n.hasSuffix("." + root), !n.contains("@"), DomainLookup.domain(from: n) == n, seen.insert(n).inserted else { return nil }
            return n
        }
    }

    private struct SourceError: Error {}

    private static func hackerTarget(_ root: String) async throws -> [String] {
        let (data, _) = try await DomainLookup.fetch(URL(string: "https://api.hackertarget.com/hostsearch/?q=\(root)")!)
        let text = String(decoding: data, as: UTF8.self)
        // Günlük sınır dolunca da 200 döner; cevapta virgül olmaz.
        guard text.contains(",") || text.contains("No DNS") else { throw SourceError() }
        return text.split(separator: "\n").compactMap { $0.split(separator: ",").first.map(String.init) }
    }

    private static func certSpotter(_ root: String) async throws -> [String] {
        struct Issuance: Decodable { let dns_names: [String] }
        var url = URL(string: "https://api.certspotter.com/v1/issuances?domain=\(root)&include_subdomains=true&expand=dns_names"), names: [String] = []
        for page in 0..<3 {
            guard let u = url, u.host() == "api.certspotter.com" else { break }
            do {
                let (data, response) = try await DomainLookup.fetch(u)
                names += try JSONDecoder().decode([Issuance].self, from: data).flatMap(\.dns_names)
                url = response.value(forHTTPHeaderField: "Link")?.firstMatch(of: /<([^>]+)>;\s*rel="next"/).flatMap { URL(string: String($0.1)) }
            } catch { if page == 0 { throw error } else { break } }
        }
        return names
    }

    private static func crtSh(_ root: String) async throws -> [String] {
        struct Entry: Decodable { let name_value: String }
        let (data, _) = try await DomainLookup.fetch(URL(string: "https://crt.sh/?q=%25.\(root)&output=json&exclude=expired")!, timeout: 25)
        return try JSONDecoder().decode([Entry].self, from: data).flatMap { $0.name_value.components(separatedBy: "\n") }
    }
}

struct SubdomainsView: View {
    let finder: SubdomainFinder
    let browser: Browser
    @State private var filter = Filter.all

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Hepsi", cloudflare = "Cloudflare", direct = "Cloudflare değil", closed = "Kapalı"
        var id: Self { self }

        func accepts(_ s: Subdomain) -> Bool {
            switch self {
            case .all: true
            case .cloudflare: s.isCloudflare
            case .direct: !s.addresses.isEmpty && !s.isCloudflare
            case .closed: s.state == .closed || s.state == .unanswered
            }
        }
    }

    /// Açık olanlar önde, kendi içinde alfabetik; ana ad en başta.
    static func sorted(_ items: [Subdomain], root: String) -> [Subdomain] {
        func rank(_ s: Subdomain) -> Int { s.name == root ? 0 : s.state == .closed || s.state == .unanswered ? 2 : 1 }
        return items.sorted { (rank($0), $0.name) < (rank($1), $1.name) }
    }

    var body: some View {
        let list = Self.sorted(finder.items.filter(filter.accepts), root: finder.root)
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Picker("Göster", selection: $filter) {
                    ForEach(Filter.allCases) { f in Text("\(f.rawValue) \(finder.items.count(where: f.accepts))").tag(f) }
                }
                .labelsHidden().fixedSize()
                if finder.isSearching { ProgressView().controlSize(.small); Text("Aranıyor…").foregroundStyle(.secondary) }
                Spacer()
                Button("Listeyi Kopyala", systemImage: "doc.on.doc") {
                    copy(list.map { "\($0.name)\t\($0.addresses.joined(separator: ", "))\t\($0.addresses.isEmpty ? "-" : $0.isCloudflare ? "Cloudflare" : "Cloudflare değil")" }.joined(separator: "\n"))
                }
                .disabled(list.isEmpty)
                Button("c99.nl'de Ara", systemImage: "arrow.up.right.square") {
                    copy(finder.root)
                    browser.newTab(url: URL(string: "https://subdomainfinder.c99.nl/")!)
                }
                .help("\(finder.root) kopyalanır, açılan siteye yapıştırabilirsin")
            }
            if list.isEmpty {
                Text(finder.isSearching ? "Kayıtlara bakılıyor…" : "Gösterilecek ad yok.").font(.system(size: 15)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 50)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(list) { s in
                        row(s)
                        if s.id != list.last?.id { Divider().opacity(0.5) }
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 6)
                .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 14))
            }
            VStack(alignment: .leading, spacing: 6) {
                if !finder.failedSources.isEmpty, !finder.isSearching { Text("Cevap vermeyen kaynak: \(finder.failedSources.joined(separator: ", ")). Liste eksik olabilir.").foregroundStyle(.orange) }
                Text("Kaynaklar: HackerTarget, Cert Spotter, crt.sh ve Cloudflare DNS. Alan adı bu servislere gönderilir. Hiçbir araç bütün adları bulamaz.").foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
        }
    }

    private func row(_ s: Subdomain) -> some View {
        HStack(spacing: 16) {
            Button(s.name) { browser.newTab(url: URL(string: "https://\(s.name)/")!) }
                .buttonStyle(.link).foregroundStyle(s.addresses.isEmpty ? .secondary : .primary).font(.system(size: 14)).lineLimit(1).truncationMode(.middle)
                .help("Yeni sekmede aç")
            Spacer(minLength: 12)
            if let ip = s.addresses.first {
                Text(ip + (s.addresses.count > 1 ? "  +\(s.addresses.count - 1)" : "")).font(.system(size: 13, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled).help(s.addresses.joined(separator: "\n"))
            }
            badge(s).frame(width: 140, alignment: .leading)
        }
        .frame(minHeight: 44)
    }

    @ViewBuilder private func badge(_ s: Subdomain) -> some View {
        switch s.state {
        case .checking: ProgressView().controlSize(.small)
        case .open where s.isCloudflare: Label("Cloudflare", systemImage: "cloud.fill").foregroundStyle(.orange).font(.system(size: 13, weight: .medium))
        case .open: Label("Cloudflare değil", systemImage: "circle").foregroundStyle(.secondary).font(.system(size: 13))
        case .closed: Text("Kapalı").foregroundStyle(.tertiary).font(.system(size: 13))
        case .unanswered: Text("DNS cevap vermedi").foregroundStyle(.tertiary).font(.system(size: 13))
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
