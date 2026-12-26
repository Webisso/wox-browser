import AppKit
import SwiftUI

/// Adres çubuğunun altında açılan öneriler: geçmiş, yer işaretleri ve arama motorunun önerileri.
@Observable
final class AddressSuggester {
    struct Item: Identifiable, Equatable {
        enum Kind { case typed, search, history, bookmark }
        let id: String
        let kind: Kind
        let title: String
        var detail = ""
        let url: URL
        /// Ok tuşuyla seçilince kutuya yazılan.
        let fill: String
    }

    private(set) var items: [Item] = []
    private(set) var selection: Int?
    /// Ok tuşlarıyla gezerken de kullanıcının yazdığı metin durur.
    @ObservationIgnored private var typed = ""
    @ObservationIgnored private var search: Task<Void, Never>?
    /// Tıklanan öneri.
    @ObservationIgnored var onPick: ((URL) -> Void)?

    var isOpen: Bool { !items.isEmpty }
    /// Return'e basınca açılacak öneri; yazılanın kendisi seçiliyse nil.
    var picked: Item? { selection.flatMap { items[safe: $0] }.flatMap { $0.kind == .typed ? nil : $0 } }

    func update(_ text: String, in browser: Browser) {
        search?.cancel()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Yeni öneriler gelene kadar uyan eskiler kalsın; liste her harfte küçülüp büyümesin.
        let kept = typed.isEmpty ? [] : items.filter { $0.kind == .search && !query.isEmpty && PaletteSearch.fold($0.title).hasPrefix(PaletteSearch.fold(query)) }
        typed = text
        items = Self.local(query, in: browser)
        items += kept.filter { k in !items.contains { $0.id == k.id } }
        selection = query.isEmpty ? nil : 0
        let engine = browser.settings.values.searchEngine
        guard browser.settings.values.showsSearchSuggestions, !browser.isTemporary, Self.isSearchable(query) else { return }
        search = Task { [weak self] in
            // Her harfte değil, yazmaya kısa bir ara verince sorulur.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let words = await SearchSuggestions.fetch(query, engine: engine)
            guard !Task.isCancelled else { return }
            self?.show(words, for: query, engine: engine)
        }
    }

    func show(_ words: [String], for query: String, engine: SearchEngine) {
        // Kullanıcı ok tuşlarıyla geziyorsa liste altından kaymasın.
        guard isOpen, (selection ?? 0) == 0, !words.isEmpty else { return }
        let new = words.filter { PaletteSearch.fold($0) != PaletteSearch.fold(query) }.prefix(5).compactMap { word in
            AddressParser.searchURL(for: word, engine: engine).map { Item(id: "ara-\(word)", kind: .search, title: word, url: $0, fill: word) }
        }
        items = items.filter { $0.kind != .search } + new
    }

    /// Seçimi taşır ve kutuya yazılacak metni verir; uçlarda yazılana döner.
    func move(_ step: Int) -> String? {
        guard isOpen else { return nil }
        let hasTyped = items[0].kind == .typed
        let next = (selection ?? -1) + step
        if next >= items.count || next < (hasTyped ? 0 : -1) {
            selection = step > 0 ? (hasTyped ? 0 : nil) : items.count - 1
        } else {
            selection = next < 0 ? nil : next
        }
        return picked?.fill ?? typed
    }

    func close() {
        search?.cancel()
        if isOpen { items = [] }
        selection = nil
        typed = ""
    }

    // MARK: Kaynaklar

    /// Boş kutuda en çok girilen adresler, yazınca uyan adresler.
    static func local(_ query: String, in browser: Browser) -> [Item] {
        var out: [Item] = [], seen: Set<String> = []
        func add(_ item: Item) { if seen.insert(key(item.url)).inserted { out.append(item) } }
        let engine = browser.settings.values.searchEngine
        if !query.isEmpty {
            guard let url = AddressParser.url(for: query, engine: engine) else { return [] }
            let isSearch = url == AddressParser.searchURL(for: query, engine: engine)
            add(Item(id: "yazilan", kind: .typed, title: query, detail: isSearch ? "\(engine.name) ile ara" : "Adresi aç", url: url, fill: query))
        } else if let now = browser.active.url {
            seen.insert(key(now))
        }
        let visits = browser.history.suggestions(query, limit: 60)
        let start = PaletteSearch.fold(query)
        // Adresi yazılanla başlayan siteler ("git" → github.com) önde; kalanlar ziyaret sayısına göre.
        let first = query.isEmpty ? [] : visits.filter { key($0.url).hasPrefix(start) }
        for v in first + visits where out.count < (query.isEmpty ? 8 : 5) {
            add(Item(id: "gecmis-\(v.url.absoluteString)", kind: .history, title: v.title.isEmpty ? key(v.url) : v.title,
                     detail: key(v.url), url: v.url, fill: v.url.absoluteString))
        }
        func links(_ list: [Bookmark]) -> [Bookmark] { list.flatMap { $0.children.map(links) ?? [$0] } }
        let words = start.split(separator: " "), limit = out.count + (query.isEmpty ? 8 - out.count : 3)
        for b in links(browser.bookmarks.items + browser.start.favorites.items) where out.count < limit {
            guard let url = b.url else { continue }
            let text = PaletteSearch.fold(b.title + " " + key(url))
            if words.allSatisfy({ text.contains($0) }) {
                add(Item(id: "yer-\(b.id)", kind: .bookmark, title: b.displayName, detail: key(url), url: url, fill: url.absoluteString))
            }
        }
        return out
    }

    /// Aynı sayfanın http/https, www ve sondaki "/" farkları tek öneri olur.
    private static func key(_ url: URL) -> String {
        let text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        return String(text.replacing(/^https?:\/\/(www\.)?/, with: "").replacing(/\/$/, with: ""))
    }

    /// Adrese benzeyen yazılar arama motoruna gönderilmez.
    static func isSearchable(_ query: String) -> Bool {
        guard !query.isEmpty, query.count <= 100 else { return false }
        if !query.contains(where: \.isWhitespace), query.contains(where: { ":/@".contains($0) }) { return false }
        return !query.contains("://") && AddressParser.url(for: query) == AddressParser.searchURL(for: query, engine: .google)
    }
}

enum SearchSuggestions {
    /// Çerez göndermez ve saklamaz.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.timeoutIntervalForRequest = 4
        return URLSession(configuration: c)
    }()

    static func fetch(_ query: String, engine: SearchEngine) async -> [String] {
        guard let url = AddressParser.encoded(query).flatMap({ URL(string: engine.suggestPrefix + $0) }),
              let (data, _) = try? await session.data(from: url) else { return [] }
        return parse(data)
    }

    /// Hepsi aynı biçimde yanıt verir: ["yazılan", ["öneri", …], …]
    static func parse(_ data: Data) -> [String] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [Any], list.count > 1 else { return [] }
        return list[1] as? [String] ?? []
    }
}

/// Kutunun altında açılan liste.
struct SuggestionList: View {
    let suggester: AddressSuggester

    var body: some View {
        if suggester.isOpen {
            VStack(spacing: 1) {
                ForEach(Array(suggester.items.enumerated()), id: \.element.id) { i, item in
                    SuggestionRow(item: item, isSelected: i == suggester.selection) { suggester.onPick?(item.url) }
                }
            }
            .padding(6)
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
            .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        }
    }
}

private struct SuggestionRow: View {
    let item: AddressSuggester.Item
    let isSelected: Bool
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Group {
                switch item.kind {
                case .search: Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                case .typed: Image(systemName: item.detail == "Adresi aç" ? "globe" : "magnifyingglass").foregroundStyle(.secondary)
                case .history, .bookmark: SiteIcon(url: item.url, title: item.title)
                }
            }
            .frame(width: 20)
            Text(item.title).lineLimit(1).layoutPriority(1)
            if !item.detail.isEmpty { Text(item.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            Spacer(minLength: 0)
            if item.kind == .bookmark { Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(.secondary) }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.quaternary.opacity(hovering ? 0.8 : 0)), in: .rect(cornerRadius: 8))
        // Fareye basılınca seçilir; bırakılmasını beklersek kutu odağı kaybedip listeyi kapatır.
        .overlay { TabMouseArea(onPress: pick, onDrag: { _ in }, onRelease: {}, onMiddleClick: {}) }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { pick() }
    }
}
