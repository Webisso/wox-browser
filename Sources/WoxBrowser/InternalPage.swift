import SwiftUI

/// Tarayıcının kendi sayfaları; web sayfası gibi sekmede açılır.
enum InternalPage: String, CaseIterable {
    case history = "gecmis", downloads = "indirilenler"

    static let scheme = "wox"

    init?(_ url: URL?) {
        guard let url, url.scheme?.lowercased() == Self.scheme, let page = Self(rawValue: url.host()?.lowercased() ?? "") else { return nil }
        self = page
    }

    var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }

    var title: String {
        switch self {
        case .history: "Geçmiş"
        case .downloads: "İndirilenler"
        }
    }

    var symbol: String {
        switch self {
        case .history: "clock"
        case .downloads: "arrow.down.circle"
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(page.title, systemImage: page.symbol)
                .font(.system(size: 28, weight: .bold)).padding(.horizontal, 16).padding(.top, 40).padding(.bottom, 18)
            switch page {
            case .history: HistoryPage()
            case .downloads: DownloadsPage()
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
        Menu("Sekme Grupları", systemImage: "rectangle.on.rectangle") { TabGroupMenuItems(browser: browser) }
        Divider()
        Button("Geçmiş", systemImage: "clock") { browser.show(.history) }
        Button("İndirilenler", systemImage: "arrow.down.circle") { browser.show(.downloads) }
        Menu("Yer İşaretleri", systemImage: "star") {
            Button("Sayfayı Adını Seçerek Ekle…") { BookmarkEditor.addPage(of: browser) }.disabled(tab.url == nil || tab.internalPage != nil)
            Button("Yeni Klasör…") { BookmarkEditor.newFolder(in: browser.bookmarks) }
            Button("İçe Aktar…") { BookmarkImporter.run(into: browser) }
            Divider()
            Toggle("Çubuğu Göster", isOn: Bindable(manager.settings).values.showsBookmarkBar)
            BarStylePicker(settings: manager.settings)
            Divider()
            Button("Yer İşaretlerini Yönet…") { manager.showSettings(.bookmarks) }
        }
        .disabled(browser.isTemporary)
        Button("Çerezler ve Site Verisi", systemImage: "circle.grid.2x2") { manager.showLibrary(.cookies) }
        Divider()
        Menu("Yakınlaştırma: %\(Int((browser.zoom(for: tab.url) * 100).rounded()))", systemImage: "plus.magnifyingglass") {
            Button("Yakınlaştır") { browser.zoom(1) }
            Button("Uzaklaştır") { browser.zoom(-1) }
            Button("Gerçek Boyut") { browser.zoom(0) }
        }
        .disabled(tab.webView == nil)
        Button("Sayfada Bul…", systemImage: "text.magnifyingglass") { DispatchQueue.main.async { browser.startFind() } }
            .disabled(tab.webView == nil)
        Button("Komut Paleti…", systemImage: "command") { browser.showsPalette = true }
        Divider()
        Button("Ayarlar…", systemImage: "gearshape") { manager.showSettings() }
    }
}
