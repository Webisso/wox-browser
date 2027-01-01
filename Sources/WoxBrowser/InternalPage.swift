import SwiftUI

/// Tarayıcının kendi sayfaları; web sayfası gibi sekmede açılır.
enum InternalPage: String, CaseIterable {
    case history = "gecmis", downloads = "indirilenler", lookup = "sorgu", chat = "sohbet", bookmarks = "yer-isaretleri", domains = "domain", passwords = "sifreler", ssh = "ssh", images = "gorsel", sql = "sql"

    static let scheme = "wox"

    init?(_ url: URL?) {
        guard let url, url.scheme?.lowercased() == Self.scheme, let page = Self(rawValue: url.host()?.lowercased() ?? "") else { return nil }
        self = page
    }

    var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }

    static func lookupURL(_ domain: String) -> URL { lookup.url.appending(path: domain) }

    /// Sorgu sayfasının adresindeki alan adı.
    static func domain(_ url: URL?) -> String? {
        guard let url, Self(url) == .lookup else { return nil }
        return DomainLookup.domain(from: url.path().trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    static func searchURL(_ name: String) -> URL { domains.url.appending(path: name) }

    /// Boş alan adı sayfasının adresindeki ad.
    static func searchName(_ url: URL?) -> String? {
        guard let url, Self(url) == .domains, let (name, suffix) = DomainSearch.split(url.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))) else { return nil }
        return suffix.map { "\(name).\($0)" } ?? name
    }

    static func sshURL(_ id: SSHServer.ID) -> URL { ssh.url.appending(path: id.uuidString.lowercased()) }

    /// Terminal sekmesinin adresindeki sunucu; sunucu listesinde nil.
    static func sshID(_ url: URL?) -> SSHServer.ID? {
        guard let url, Self(url) == .ssh else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    static func sqlURL(_ id: SQLServer.ID) -> URL { sql.url.appending(path: id.uuidString.lowercased()) }

    /// Veritabanı sekmesinin adresindeki sunucu; sunucu listesinde nil.
    static func sqlID(_ url: URL?) -> SQLServer.ID? {
        guard let url, Self(url) == .sql else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    static func chatURL(_ id: UUID) -> URL { chat.url.appending(path: id.uuidString.lowercased()) }

    /// Sohbet sayfasının adresindeki sohbet.
    static func chatID(_ url: URL?) -> UUID? {
        guard let url, Self(url) == .chat else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    /// Adresin tanınan bölümü.
    static func clean(_ url: URL) -> URL? { domain(url).map(lookupURL) ?? searchName(url).map(searchURL) ?? chatID(url).map(chatURL) ?? sshID(url).map(sshURL) ?? sqlID(url).map(sqlURL) ?? Self(url)?.url }
    static func title(_ url: URL) -> String? { domain(url).map { "\($0) sorgusu" } ?? Self(url)?.title }

    var title: String {
        switch self {
        case .history: "Geçmiş"
        case .downloads: "İndirilenler"
        case .lookup: "Alan Adı Sorgula"
        case .chat: "Claude Sohbeti"
        case .bookmarks: "Yer İşaretleri"
        case .domains: "Boş Alan Adı Bul"
        case .passwords: "Şifreler"
        case .ssh: "SSH Sunucuları"
        case .images: "Görsel Üret"
        case .sql: "Veritabanları"
        }
    }

    var symbol: String {
        switch self {
        case .history: "clock"
        case .downloads: "arrow.down.circle"
        case .lookup: "network"
        case .chat: "sparkles"
        case .bookmarks: "star"
        case .domains: "globe"
        case .passwords: "key"
        case .ssh: "terminal"
        case .images: "photo"
        case .sql: "cylinder.split.1x2"
        }
    }
}

/// Geçmiş ve indirilenlerin arama kutusu.
struct PageSearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain)
        }
        .font(.system(size: 14))
        .padding(.horizontal, 14).frame(height: 36)
        .background(.quaternary.opacity(0.6), in: .capsule)
    }
}

struct InternalPageView: View {
    let page: InternalPage
    let tab: Tab

    var body: some View {
        if page == .chat { ChatPage(tab: tab) }
        else if page == .images { ImagePage() }
        else if let id = InternalPage.sshID(tab.url) { TerminalPage(tab: tab, serverID: id).id(tab.id) }
        else if let id = InternalPage.sqlID(tab.url) { SQLWorkspace(tab: tab, serverID: id).id(tab.id) }
        else { framed }
    }

    private var framed: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(page.title, systemImage: page.symbol)
                .font(.system(size: 28, weight: .bold)).padding(.horizontal, 16).padding(.top, 40).padding(.bottom, 18)
            switch page {
            case .history: HistoryPage()
            case .downloads: DownloadsPage()
            case .lookup: LookupPage(tab: tab, domain: InternalPage.domain(tab.url))
            case .bookmarks: BookmarksPage()
            case .passwords: PasswordsPage()
            case .ssh: SSHPage()
            case .sql: SQLPage()
            case .domains: DomainSearchPage(tab: tab)
            case .chat, .images: EmptyView()
            }
        }
        .controlSize(.large)
        .frame(maxWidth: 1080)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Araç çubuğunun en sağındaki ayarlar düğmesinin menüsü.
struct MainMenuItems: View {
    let browser: Browser
    let manager: ProfileManager

    var body: some View {
        let tab = browser.active
        Button("Yeni Sekme", systemImage: "plus") { browser.newTab() }
        Button("Yeni Geçici Pencere", systemImage: "eyeglasses") { manager.openTemporaryWindow() }
        IconMenu("Sekme Grupları", systemImage: "rectangle.on.rectangle") { TabGroupMenuItems(browser: browser) }
        Divider()
        Button("Geçmiş", systemImage: "clock") { browser.show(.history) }
        Button("İndirilenler", systemImage: "arrow.down.circle") { browser.show(.downloads) }
        IconMenu("Yer İşaretleri", systemImage: "star") {
            Button("Sayfayı Ekle…", systemImage: "star") { BookmarkEditor.addPage(of: browser) }.disabled(tab.url == nil || tab.internalPage != nil)
            Button("Yeni Klasör…", systemImage: "folder.badge.plus") { BookmarkEditor.newFolder(in: browser.bookmarks) }
            Button("İçe Aktar…", systemImage: "square.and.arrow.down") { BookmarkImporter.run(into: browser) }
            Button("Dışa Aktar…", systemImage: "square.and.arrow.up") { BookmarkImporter.export(from: browser) }.disabled(browser.bookmarks.items.isEmpty)
            Divider()
            BarPlaceMenu(settings: manager.settings)
            BarStylePicker(settings: manager.settings)
            Divider()
            Button("Yer İşaretlerini Yönet…", systemImage: "list.bullet") { browser.show(.bookmarks) }
        }
        .disabled(browser.isTemporary)
        Button("Şifreler", systemImage: "key") { browser.show(.passwords) }.disabled(browser.isTemporary)
        Button("SSH Sunucuları", systemImage: "terminal") { browser.show(.ssh) }
        Button("Veritabanları", systemImage: "cylinder.split.1x2") { browser.show(.sql) }
        IconMenu("Uygulamalar", systemImage: "square.grid.2x2") { WebAppMenuItems(browser: browser, manager: manager) }
        Button("Çerezler ve Site Verisi", systemImage: "circle.grid.2x2") { manager.showLibrary(.cookies) }
        Divider()
        // Yerine − %100 + satırı konur.
        Button(MainMenuButton.zoomTitle, systemImage: "plus.magnifyingglass") {}
        Button("Sayfada Bul…", systemImage: "text.magnifyingglass") { DispatchQueue.main.async { browser.startFind() } }
            .disabled(tab.webView == nil)
        Button(browser.showsChat ? "Claude Panelini Kapat" : "Claude ile Sohbet", systemImage: "sparkles") { browser.showsChat.toggle() }
        Button(browser.showsImages ? "Görsel Panelini Kapat" : "Görsel Üret ve Düzenle", systemImage: "photo") { browser.showsImages.toggle() }
        Button(browser.showsSpeed ? "Hız Testini Kapat" : "İnternet Hız Testi", systemImage: "speedometer") { browser.showsSpeed.toggle() }
        Button("Komut Paleti…", systemImage: "command") { browser.showsPalette = true }
        Button("Alan Adı Sorgula", systemImage: "network") { browser.lookUpActiveSite() }
        Divider()
        Button("Ayarlar…", systemImage: "gearshape") { manager.showSettings() }
        Button("WoxBrowser Hakkında", systemImage: "info.circle") { manager.showAbout() }
    }
}
