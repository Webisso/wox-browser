import AppKit
import SwiftUI
import WebKit

/// Sitenin hangi ortam olduğu; araç çubuğunun altında renkli şerit olarak görünür.
enum SiteEnvironment: String, Codable, CaseIterable, Identifiable {
    case production, test, local, hidden
    var id: Self { self }

    var name: String {
        switch self {
        case .production: "Canlı"
        case .test: "Test"
        case .local: "Yerel"
        case .hidden: "Şerit gösterme"
        }
    }

    var symbol: String {
        switch self {
        case .production: "globe"
        case .test: "testtube.2"
        case .local: "laptopcomputer"
        case .hidden: "eye.slash"
        }
    }

    var color: Color? {
        switch self {
        case .production: .red
        case .test: .yellow
        case .local: .green
        case .hidden: nil
        }
    }

    /// Önce kullanıcının işareti, yoksa adresten tahmin. Canlı ortam tahmin edilemez, işaretlenmesi gerekir.
    static func of(_ url: URL?, marked: [String: SiteEnvironment]) -> SiteEnvironment {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host()?.lowercased() else { return .hidden }
        if let mark = marked[key(url) ?? host] { return mark }

        if host == "localhost" || host == "[::1]" || host == "::1" { return .local }
        if [".localhost", ".local", ".test", ".internal"].contains(where: host.hasSuffix) { return .local }
        let parts = host.split(separator: ".").map { UInt8($0) }
        if parts.count == 4, let a = parts[0], let b = parts[1], parts[2] != nil, parts[3] != nil {
            let isPrivate = a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b))
            return isPrivate ? .local : .hidden
        }
        // Yalnızca alt alan adına bakılır: "staging.firma.com" evet, "test.com" hayır.
        let words: Set = ["staging", "stage", "stg", "test", "dev", "qa", "uat", "preview", "preprod", "sandbox"]
        let sub = host.split(separator: ".").dropLast(2).flatMap { $0.split(separator: "-") }.map(String.init)
        return sub.contains(where: words.contains) ? .test : .hidden
    }

    /// İşaretler adres ve port için tutulur: localhost:3000 ile localhost:8080 farklı olabilir.
    static func key(_ url: URL?) -> String? {
        guard let host = url?.host()?.lowercased() else { return nil }
        return url?.port.map { "\(host):\($0)" } ?? host
    }
}

/// Tek bir sitenin çerez ve önbelleği.
enum SiteData {
    enum Kind {
        case cookies, cache, everything

        var types: Set<String> {
            switch self {
            case .cookies: [WKWebsiteDataTypeCookies]
            case .cache: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache]
            case .everything: WKWebsiteDataStore.allWebsiteDataTypes()
            }
        }
    }

    /// WebKit veriyi kayıtlı alan adına göre tutar: "app.ornek.com" için "ornek.com" kaydı.
    static func matches(_ host: String, record: String) -> Bool {
        let h = host.lowercased(), r = record.lowercased()
        return h == r || h.hasSuffix("." + r)
    }

    static func records(for host: String, _ kind: Kind, in store: WKWebsiteDataStore) async -> [WKWebsiteDataRecord] {
        await store.dataRecords(ofTypes: kind.types).filter { matches(host, record: $0.displayName) }
    }

    static func delete(_ kind: Kind, for host: String, in store: WKWebsiteDataStore) async {
        let found = await records(for: host, kind, in: store)
        await store.removeData(ofTypes: kind.types, for: found)
    }

    /// Onay alır, siler ve sayfayı yeniler.
    static func confirmAndDelete(_ kind: Kind, in browser: Browser) {
        let tab = browser.active
        guard let host = tab.url?.host() else { return }
        Task {
            let store = browser.configuration.websiteDataStore
            // Önbellek yeniden indirilebilir; yalnızca oturum kaybettirenleri soruyoruz.
            if kind != .cache {
                let site = await records(for: host, .everything, in: store).first?.displayName ?? host
                let a = NSAlert()
                a.messageText = kind == .cookies ? "\(site) çerezleri silinsin mi?" : "\(site) sitesinin bütün verisi silinsin mi?"
                a.informativeText = "Bu profildeki oturumun kapanabilir. \(site) altındaki bütün adresleri etkiler ve geri alınamaz."
                a.addButton(withTitle: "Sil").hasDestructiveAction = true
                a.addButton(withTitle: "Vazgeç")
                guard a.runModal() == .alertFirstButtonReturn else { return }
            }
            await delete(kind, for: host, in: store)
            if browser.tabs.contains(where: { $0 === tab }), !tab.isSleeping { tab.reloadIgnoringCache() }
        }
    }
}

/// Hem menü çubuğundaki Geliştirici menüsü hem araç çubuğundaki düğme bunu gösterir.
struct DeveloperMenuItems: View {
    let browser: Browser?
    /// Menü çubuğundaki kopyada verilir: komut, basıldığı anda öndeki pencereye gider. Kısayollar da yalnızca orada tanımlanır.
    var front: (() -> Browser?)?
    private var hasShortcuts: Bool { front != nil }
    private var target: Browser? { front.map { $0() } ?? browser }

    var body: some View {
        let tab = browser?.active
        let isWeb = ["http", "https"].contains(tab?.url?.scheme?.lowercased())
        Button("Web Denetçisi", systemImage: "hammer") { if let w = target?.active.webView { Inspector.toggle(for: w) } }
            .keyboardShortcut(hasShortcuts ? KeyboardShortcut("i", modifiers: [.command, .option]) : nil)
            .disabled(tab?.webView == nil)
        Button("Önbelleksiz Yenile", systemImage: "arrow.clockwise") { target?.active.reloadIgnoringCache() }
            .keyboardShortcut(hasShortcuts ? KeyboardShortcut("r", modifiers: [.command, .shift]) : nil)
            .disabled(tab?.url == nil)
        Button("Ekran Boyutları", systemImage: "macbook.and.iphone") { let tab = target?.active; tab?.setDevices(tab?.devices.isEmpty == true ? [.phone, .tablet, .laptop] : []) }
            .keyboardShortcut(hasShortcuts ? KeyboardShortcut("r", modifiers: [.command, .option]) : nil)
            .disabled(tab?.webView == nil)
        Button("Sayfa Hızı (Lighthouse)…", systemImage: "gauge.with.needle") { target?.measurePage() }.disabled(browser == nil)
        Divider()
        Group {
            Button("Bu Sitenin Önbelleğini Sil ve Yenile", systemImage: "arrow.triangle.2.circlepath") { if let browser = target { SiteData.confirmAndDelete(.cache, in: browser) } }
            Button("Bu Sitenin Çerezlerini Sil…", systemImage: "circle.grid.2x2") { if let browser = target { SiteData.confirmAndDelete(.cookies, in: browser) } }
            Button("Bu Sitenin Bütün Verisini Sil…", systemImage: "trash") { if let browser = target { SiteData.confirmAndDelete(.everything, in: browser) } }
        }
        .disabled(!isWeb)
        Divider()
        Group {
            Button("Boş Alan Adı Bul", systemImage: "magnifyingglass") { target?.show(.domains) }
            Button("Alan Adı Sorgula", systemImage: "network") { target?.lookUpActiveSite() }
        }
        .disabled(browser == nil)
        if let browser, let key = SiteEnvironment.key(tab?.url), isWeb {
            let settings = browser.settings
            IconMenu("Ortam: \(key)", systemImage: "server.rack") {
                Picker("Ortam", selection: Binding<SiteEnvironment?>(
                    get: { settings.values.environments[key] },
                    set: { settings.values.environments[key] = $0 }
                )) {
                    Label("Otomatik", systemImage: "wand.and.stars").tag(SiteEnvironment?.none)
                    ForEach(SiteEnvironment.allCases) { Label($0.name, systemImage: $0.symbol).tag(SiteEnvironment?.some($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
    }
}
