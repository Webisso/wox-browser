import AppKit
import SwiftUI

struct PaletteItem: Identifiable {
    enum Icon { case symbol(String), site(URL?), sleeping }
    let id: String
    let title: String
    var subtitle = ""
    let icon: Icon
    let action: () -> Void
}

enum PaletteSearch {
    /// Büyük/küçük harf, Türkçe karakter ve ı/i farkını yok sayar.
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "ı", with: "i")
    }

    /// Yazılan her kelime geçmeli; başta geçen daha önde. Uymuyorsa nil.
    static func score(_ item: PaletteItem, _ words: [String]) -> Int? {
        let title = fold(item.title), all = title + " " + fold(item.subtitle)
        var total = 0
        for w in words {
            if title.hasPrefix(w) { total += 4 }
            else if title.contains(" " + w) { total += 3 }
            else if title.contains(w) { total += 2 }
            else if all.contains(w) { total += 1 }
            else { return nil }
        }
        return total
    }

    static func filter(_ items: [PaletteItem], _ query: String, limit: Int = 50) -> [PaletteItem] {
        let words = fold(query).split(separator: " ").map(String.init)
        if words.isEmpty { return Array(items.prefix(limit)) }
        var groups: [Int: [PaletteItem]] = [:]
        for item in items {
            if let points = score(item, words) { groups[points, default: []].append(item) }
        }
        // Eşit puanda ilk sıra korunur (önce sekmeler, sonra komutlar…).
        let ordered = groups.keys.sorted(by: >).flatMap { groups[$0] ?? [] }
        return Array(ordered.prefix(limit))
    }
}

/// ⌘K: açık sekmeler, komutlar, yer işaretleri, yerel sunucular ve profiller tek kutuda.
struct CommandPalette: View {
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager
    @State private var query = ""
    @State private var selection = 0
    @State private var items: [PaletteItem] = []

    var body: some View {
        let results = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.18).contentShape(.rect).onTapGesture { close() }
            VStack(spacing: 0) {
                PaletteField(text: $query, onMove: { step in
                    if !results.isEmpty { selection = (selection + step + results.count) % results.count }
                }, onSubmit: { run(results, selection) }, onCancel: close)
                    .frame(height: 24).padding(14)
                Divider()
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { i, item in
                                row(item, selected: i == selection)
                                    .id(i)
                                    .onTapGesture { run(results, i) }
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: min(380, CGFloat(results.count) * 36 + 12))
                    .onChange(of: selection) { scroller.scrollTo(selection) }
                }
            }
            .frame(width: 580)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
            .padding(.top, 70)
        }
        .onChange(of: query) { selection = 0 }
        .onAppear { items = PaletteItems.all(browser: browser, manager: manager) }
        .task {
            await manager.localServers.refresh()
            items = PaletteItems.all(browser: browser, manager: manager)
        }
    }

    /// En altta her zaman "ara veya aç" bulunur.
    private var results: [PaletteItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        var list = PaletteSearch.filter(items, q)
        if q.count >= 2 {
            let known = Set(list.map(\.id))
            list += browser.history.suggestions(q).map { v in
                PaletteItem(id: "gecmis-\(v.url.absoluteString)", title: v.title.isEmpty ? v.url.absoluteString : v.title,
                            subtitle: "Geçmiş · \(v.url.host(percentEncoded: false) ?? "")", icon: .site(v.url)) { [browser] in browser.newTab(url: v.url) }
            }.filter { !known.contains($0.id) }
        }
        if !q.isEmpty, let url = AddressParser.url(for: q, engine: browser.settings.values.searchEngine) {
            let isSearch = url.absoluteString.hasPrefix(browser.settings.values.searchEngine.prefix)
            list.append(PaletteItem(id: "ara", title: isSearch ? "“\(q)” için ara" : "\(url.absoluteString) adresini aç",
                                    subtitle: isSearch ? browser.settings.values.searchEngine.name : "",
                                    icon: .symbol(isSearch ? "magnifyingglass" : "globe")) { [browser] in browser.newTab(url: url) })
        }
        return list
    }

    private func run(_ results: [PaletteItem], _ i: Int) {
        guard results.indices.contains(i) else { return }
        close()
        results[i].action()
    }

    private func close() {
        browser.showsPalette = false
        DispatchQueue.main.async { browser.focusPage() }
    }

    private func row(_ item: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Group {
                switch item.icon {
                case .symbol(let name): Image(systemName: name).foregroundStyle(.secondary)
                case .site(let url): SiteIcon(url: url, title: item.title)
                case .sleeping: Image(systemName: "zzz").foregroundStyle(.tint)
                }
            }
            .frame(width: 20)
            Text(item.title).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 8)
            Text(item.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(selected ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

enum PaletteItems {
    static func all(browser: Browser, manager: ProfileManager) -> [PaletteItem] {
        tabs(browser, manager) + commands(browser, manager) + servers(browser, manager) + bookmarks(browser) + profiles(manager)
    }

    /// Açık bütün pencerelerin sekmeleri; bu pencereninkiler önde.
    private static func tabs(_ browser: Browser, _ manager: ProfileManager) -> [PaletteItem] {
        let others = manager.openBrowsers.filter { $0.browser !== browser }
        return ([(nil as Profile?, browser)] + others.map { ($0.profile, $0.browser) }).flatMap { profile, b in
            b.tabs.filter { !(b === browser && $0.id == b.activeID) }.map { tab in
                PaletteItem(id: "sekme-\(tab.id)", title: tab.displayTitle,
                            subtitle: [profile?.name, b.group(tab.groupID)?.displayName, tab.url?.host(percentEncoded: false)].compactMap(\.self).joined(separator: " · "),
                            icon: tab.isSleeping ? .sleeping : .site(tab.url)) {
                    if profile != nil { manager.show(b) }
                    b.select(tab)
                }
            }
        }
    }

    private static func commands(_ b: Browser, _ m: ProfileManager) -> [PaletteItem] {
        func command(_ title: String, _ symbol: String, _ keys: String = "", _ action: @escaping () -> Void) -> PaletteItem {
            PaletteItem(id: "komut-\(title)", title: title, subtitle: keys, icon: .symbol(symbol), action: action)
        }
        var list = [
            command("Yeni Sekme", "plus", "⌘N") { b.newTab() },
            command("Kapanan Sekmeyi Yeniden Aç", "arrow.uturn.backward", "⇧⌘T") { m.reopenClosed() },
            command("Yeni Geçici Pencere", "eyeglasses", "⇧⌘N") { m.openTemporaryWindow() },
        ]
        list.append(command("Sekmeyi Yeni Gruba Ekle", "plus.rectangle.on.folder", "⌥⌘G") { b.startGroup(with: b.active) })
        if b.active.url != nil {
            list += [
                command("Sekmeyi Kapat", "xmark", "⌘W") { DispatchQueue.main.async { b.closeAsking(b.active) } },
                command("Yenile", "arrow.clockwise", "⌘R") { b.active.reload() },
                command("Siteyi Uygulama Olarak Yükle", "arrow.down.app") { Task { await m.webApps.install(from: b) } },
                command("Önbelleksiz Yenile", "arrow.clockwise.circle", "⇧⌘R") { b.active.reloadIgnoringCache() },
                command("Sayfada Bul", "text.magnifyingglass", "⌘F") { DispatchQueue.main.async { b.startFind() } },
                command("Ekran Boyutları", "ipad.and.iphone", "⌥⌘R") {
                    b.active.setDevices(b.active.devices.isEmpty ? [.phone, .tablet, .laptop] : [])
                },
                command("Bu Sitenin Önbelleğini Sil ve Yenile", "trash") { SiteData.confirmAndDelete(.cache, in: b) },
                command("Bu Sitenin Çerezlerini Sil…", "trash") { SiteData.confirmAndDelete(.cookies, in: b) },
                command("Bu Sitenin Bütün Verisini Sil…", "trash") { SiteData.confirmAndDelete(.everything, in: b) },
                command("Sayfayı Yer İşaretlerine Ekle", "star", "⌘D") { DispatchQueue.main.async { BookmarkEditor.addPage(of: b) } },
                command("Ekran Görüntüsü: Görünen Alan", "camera") { b.capture(.visible) },
                command("Ekran Görüntüsü: Tam Sayfa", "camera", "⇧⌘S") { b.capture(.fullPage) },
                command("Ekran Görüntüsü: Öğe Seç", "camera.viewfinder", "⌥⌘S") { DispatchQueue.main.async { b.capture(.element) } },
                command("Renk Seç", "eyedropper") { b.pickColor() },
                command("Yazı Tipi Bilgisi", "textformat") { DispatchQueue.main.async { b.showOverlay(.font) } },
                command("Cetvel", "ruler") { DispatchQueue.main.async { b.showOverlay(.ruler) } },
                command("Formu Örnek Bilgilerle Doldur", "square.and.pencil") { b.fillForm() },
                command("Sayfanın QR Kodu", "qrcode") { b.showQR() },
                command("Videoyu Pencere İçinde Pencere Yap", "pip.enter", "⌥⌘P") { b.togglePictureInPicture() },
                command("Bu Sitede Kopyalamaya İzin Ver/Verme", "doc.on.doc") { b.toggleCopyUnlock() },
                command("Web Denetçisi", "hammer", "⌥⌘I") { if let w = b.active.webView { Inspector.toggle(for: w) } },
            ]
        }
        list += [
            command("Yer İşareti Çubuğunu Burada Göster/Gizle", "menubar.rectangle", "⇧⌘B") { b.toggleBookmarkBar() },
            command("Sayfaları Karart (Aç/Kapat)", "moon", "⇧⌘D") { b.settings.values.darkPages.toggle() },
            command("Geçmişi Göster", "clock", "⌘Y") { b.show(.history) },
            command("İndirilenler", "arrow.down.circle", "⌥⌘L") { b.show(.downloads) },
            command("Şifreler", "key") { b.show(.passwords) },
            command("SSH Sunucuları", "terminal") { b.show(.ssh) },
            command("Veritabanları (MySQL, SQL sorgusu)", "cylinder.split.1x2") { b.show(.sql) },
            command("Alan Adı Sorgula (alt alan adları, DNS, WHOIS, yönlendirme)", "network") { b.lookUpActiveSite() },
            command("Boş Alan Adı Bul (domain ara)", "globe") { b.show(.domains) },
            command("Claude ile Sohbet (paneli aç/kapat)", "sparkles", "⌥⌘A") { b.showsChat.toggle() },
            command("Yeni Claude Sohbeti Sekmesi", "sparkles") { b.showChat(b.chats.new().id) },
            command("Görsel Üret ve Düzenle (paneli aç/kapat)", "photo", "⇧⌘A") { b.showsImages.toggle() },
            command("Görsel Üret Sekmesi", "photo") { b.show(.images) },
            command("İnternet Hız Testi (IP, yerel IP, gecikme)", "speedometer") { b.showsSpeed.toggle() },
            command("Sayfa Hızı: Lighthouse (mobil, masaüstü)", "gauge.with.needle") { b.measurePage() },
            command("Çerez Yöneticisi", "circle.grid.2x2") { m.showLibrary(.cookies) },
            command("Yerel Depo (localStorage)", "externaldrive") { m.showLibrary(.storage) },
            command("Ayarlar", "gearshape", "⌘,") { m.showSettings() },
            command("Güncellemeleri Denetle", "arrow.triangle.2.circlepath") { m.checkForUpdates() },
            command("Yeni Profil", "person.badge.plus") { m.askForNewProfile() },
        ]
        list += b.ssh.items.map { s in
            PaletteItem(id: "ssh-\(s.id)", title: "Bağlan: \(s.displayName)", subtitle: s.address, icon: .symbol("terminal")) { b.connect(to: s) }
        }
        list += b.sql.items.map { s in
            PaletteItem(id: "sql-\(s.id)", title: "Veritabanı: \(s.displayName)", subtitle: s.address, icon: .symbol("cylinder.split.1x2")) { b.connect(to: s) }
        }
        return list
    }

    private static func servers(_ b: Browser, _ m: ProfileManager) -> [PaletteItem] {
        m.localServers.servers.map { s in
            PaletteItem(id: "sunucu-\(s.port)", title: "localhost:\(s.port)", subtitle: s.title ?? s.project,
                        icon: .symbol("server.rack")) { b.newTab(url: s.url) }
        }
    }

    private static func bookmarks(_ b: Browser) -> [PaletteItem] {
        func walk(_ list: [Bookmark], _ path: String) -> [PaletteItem] {
            list.flatMap { mark -> [PaletteItem] in
                if let children = mark.children { return walk(children, path + mark.displayName + " / ") }
                guard let url = mark.url else { return [] }
                return [PaletteItem(id: "yer-\(mark.id)", title: mark.displayName,
                                    subtitle: path + (url.host(percentEncoded: false) ?? ""), icon: .site(url)) { b.newTab(url: url) }]
            }
        }
        return walk(b.bookmarks.items, "")
    }

    private static func profiles(_ m: ProfileManager) -> [PaletteItem] {
        m.profiles.map { p in
            PaletteItem(id: "profil-\(p.id)", title: p.name, subtitle: "Profil", icon: .symbol("person.crop.circle")) { m.openWindow(p.id) }
        }
    }
}

/// Ok tuşlarını, Return ve Esc'i palete ileten yazı alanı.
struct PaletteField: NSViewRepresentable {
    @Binding var text: String
    let onMove: (Int) -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 17)
        f.placeholderString = "Sekme, yer işareti veya komut ara"
        f.cell?.isScrollable = true
        f.delegate = context.coordinator
        f.setAccessibilityLabel("Komut paleti")
        return f
    }

    func updateNSView(_ f: Field, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
    }

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteField
        init(_ parent: PaletteField) { self.parent = parent }

        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSTextField { parent.text = f.stringValue }
        }

        func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
            switch s {
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1)
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1)
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit()
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel()
            default: return false
            }
            return true
        }
    }
}
