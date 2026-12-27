import AppKit
import SwiftUI

/// Chrome tarzı yer işareti çubuğu: klasörler açılır menüdür, sığmayanlar » menüsüne gider.
struct BookmarkBar: View {
    @Environment(Browser.self) private var browser
    /// Listesi açık klasör; `Self.overflow` sığmayanlar listesidir.
    @State private var open: Bookmark.ID?
    @State private var closed: (id: Bookmark.ID, at: Date)?
    private static let overflow = UUID()

    var body: some View {
        let items = browser.bookmarks.items
        let style = browser.settings.values.barStyle
        GeometryReader { g in
            let visible = Self.visibleCount(items, style: style, width: g.size.width - 16)
            HStack(spacing: Self.spacing) {
                if items.isEmpty {
                    Text("Yer işareti yok. ⌘D ile sayfayı ekle veya Dosya menüsünden içe aktar.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 8)
                }
                ForEach(items.prefix(visible)) { item($0, style) }
                Color.clear.contentShape(.rect).bookmarkDrop(BookmarkTarget(index: visible), in: browser.bookmarks)
                if visible < items.count {
                    Image(systemName: "chevron.right.2").font(.system(size: 11))
                        .frame(width: Self.overflowWidth, height: 24).contentShape(.rect)
                        .onTapGesture { toggle(Self.overflow) }
                        .bookmarkDrop(BookmarkTarget(index: items.count), in: browser.bookmarks)
                        .popover(isPresented: isOpen(Self.overflow), arrowEdge: .bottom) { FolderList(folder: nil, skipping: visible) { open = nil } }
                        .help("Diğer yer işaretleri")
                        .accessibilityLabel("Diğer yer işaretleri").accessibilityAddTraits(.isButton).accessibilityAction { toggle(Self.overflow) }
                }
            }
            .padding(.horizontal, 8)
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(.rect)
            .contextMenu {
                Group {
                    Button("Yeni Klasör…", systemImage: "folder.badge.plus") { BookmarkEditor.newFolder(in: browser.bookmarks) }
                    Divider()
                    BarStylePicker(settings: browser.settings)
                    BarPlaceMenu(settings: browser.settings)
                }
                .labelStyle(.titleAndIcon)
            }
        }
        .frame(height: 30)
    }

    private func item(_ b: Bookmark, _ style: Preferences.BarStyle) -> some View {
        let width = Self.width(of: b, style: style)
        func act() { if let url = b.url { browser.open(bookmark: url) } else { toggle(b.id) } }
        return BarLabel(bookmark: b, style: style)
            .frame(width: width)
            .onTapGesture(perform: act)
            .bookmarkDrag(b, in: browser.bookmarks, length: width, axis: .horizontal)
            .contextMenu { BookmarkItemMenu(item: b, browser: browser) }
            .popover(isPresented: isOpen(b.id), arrowEdge: .bottom) { FolderList(folder: b.id) { open = nil } }
            .help(b.url.map { "\(b.displayName)\n\($0.absoluteString)" } ?? b.displayName)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(b.displayName)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { act() }
    }

    private func isOpen(_ id: Bookmark.ID) -> Binding<Bool> {
        Binding { open == id } set: { if !$0, open == id { open = nil; closed = (id, .now) } }
    }

    /// Açık listenin düğmesine basmak önce listeyi kapatır; aynı tıklama onu geri açmasın.
    private func toggle(_ id: Bookmark.ID) {
        if let closed, closed.id == id, Date.now.timeIntervalSince(closed.at) < 0.4 { return self.closed = nil }
        open = open == id ? nil : id
    }

    // MARK: Yerleşim

    static let spacing: CGFloat = 2
    static let overflowWidth: CGFloat = 26
    private static let font = NSFont.systemFont(ofSize: 12)

    static func width(of b: Bookmark, style: Preferences.BarStyle = .both) -> CGFloat {
        // Adsız öğe her görünümde yalnızca simgesiyle durur.
        if style == .icon || b.title.isEmpty { return 30 }
        let text = (b.title as NSString).size(withAttributes: [.font: font]).width
        // 16 kenar + 2 pay; simge varsa 16 simge + 5 aralık daha
        return min(180, ceil(text) + (style == .text ? 18 : 39))
    }

    /// Soldan başlayarak kaç öğe sığıyor.
    static func visibleCount(_ items: [Bookmark], style: Preferences.BarStyle = .both, width available: CGFloat) -> Int {
        let widths = items.map { width(of: $0, style: style) + spacing }
        if widths.reduce(0, +) <= available { return items.count }
        var used = overflowWidth + spacing
        var count = 0
        for w in widths {
            used += w
            if used > available { break }
            count += 1
        }
        return count
    }
}

private struct BarLabel: View {
    let bookmark: Bookmark
    let style: Preferences.BarStyle

    init(bookmark: Bookmark, style: Preferences.BarStyle) {
        self.bookmark = bookmark
        self.style = bookmark.title.isEmpty ? .icon : style
    }

    @State private var hovering = false

    private var tint: Color? { bookmark.color?.color }

    var body: some View {
        HStack(spacing: 5) {
            if style != .text {
                if bookmark.isFolder {
                    Image(systemName: tint == nil ? "folder" : "folder.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
                        .frame(width: 16)
                } else {
                    SiteIcon(url: bookmark.url, title: bookmark.title)
                }
            }
            if style != .icon {
                Text(bookmark.title).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, style == .icon ? 0 : 8)
        .frame(height: 24)
        .background((tint ?? .clear).opacity(hovering ? 0.38 : 0.22), in: .rect(cornerRadius: 6))
        .background(.quaternary.opacity(hovering ? 1 : 0), in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}

/// Çubuğun ikon/metin seçimi.
struct BarStylePicker: View {
    @Bindable var settings: AppSettings
    /// Ayarlar sayfasında ikonsuz.
    var hasIcons = true

    @ViewBuilder private func option(_ title: String, _ symbol: String) -> some View {
        if hasIcons { Label(title, systemImage: symbol) } else { Text(title) }
    }

    var body: some View {
        Picker(selection: $settings.values.barStyle) {
            option("İkon ve metin", "list.bullet.rectangle").tag(Preferences.BarStyle.both)
            option("Yalnızca ikon", "square.grid.2x2").tag(Preferences.BarStyle.icon)
            option("Yalnızca metin", "textformat").tag(Preferences.BarStyle.text)
        } label: { option("Yer İşareti Görünümü", "paintbrush") }
    }
}

/// Çubuğun nerede görüneceği.
struct BarPlaceToggles: View {
    @Bindable var settings: AppSettings
    var hasIcons = true

    private func symbol(_ p: Preferences.BarPlace) -> String {
        switch p {
        case .newTab: "plus.square"
        case .search: "magnifyingglass"
        case .sites: "globe"
        }
    }

    var body: some View {
        ForEach(Preferences.BarPlace.allCases) { place in
            Toggle(isOn: Binding { settings.values.barPlaces.contains(place) } set: { on in
                if on { settings.values.barPlaces.insert(place) } else { settings.values.barPlaces.remove(place) }
            }) {
                if hasIcons { Label(place.name, systemImage: symbol(place)) } else { Text(place.name) }
            }
        }
    }
}

struct BarPlaceMenu: View {
    let settings: AppSettings
    var body: some View { IconMenu("Çubuğu Göster", systemImage: "menubar.rectangle") { BarPlaceToggles(settings: settings) } }
}

/// Klasörün içeriği; alt klasörler iç içe menü olur.
struct BookmarkMenu: View {
    let items: [Bookmark]
    @Environment(Browser.self) private var browser

    var body: some View {
        if items.isEmpty { Text("(Boş)") }
        ForEach(items) { b in
            if let children = b.children {
                IconMenu { BookmarkMenu(items: children) } label: {
                    Label { Text(short(b.displayName)) } icon: { FolderColor.menuImage(b.color == nil ? "folder" : "folder.fill", b.color) }
                }
            } else if let url = b.url {
                Button(short(b.displayName)) { browser.open(bookmark: url) }
            }
        }
    }

    private func short(_ s: String) -> String { s.count > 60 ? s.prefix(59) + "…" : s }
}

/// Adres çubuğundaki yıldız: sayfayı ekler veya siler.
struct StarMenu: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        let tab = browser.active
        if let url = tab.url {
            let saved = browser.bookmarks.contains(url)
            IconMenu {
                if saved {
                    Button("Düzenle…", systemImage: "pencil") { BookmarkEditor.addPage(of: browser) }
                    Button("Yer İşaretini Sil", systemImage: "trash") { browser.bookmarks.remove(url: url) }
                } else {
                    Button("Çubuğa Ekle…", systemImage: "star") { BookmarkEditor.addPage(of: browser) }
                    let folders = browser.bookmarks.folders
                    if !folders.isEmpty {
                        IconMenu("Klasöre Ekle", systemImage: "folder.badge.plus") {
                            ForEach(folders) { f in
                                Button(f.path, systemImage: "folder") { BookmarkEditor.addPage(of: browser, to: f.id) }
                            }
                        }
                    }
                }
                if !browser.start.favorites.contains(url) {
                    Divider()
                    Button("Yeni Sekme Favorilerine Ekle…", systemImage: "heart") { BookmarkEditor.addPageToFavorites(of: browser) }
                }
            } label: {
                Image(systemName: saved ? "star.fill" : "star")
                    .font(.system(size: 12))
                    .foregroundStyle(saved ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 24, height: 24).contentShape(.rect)
            }
            .barMenu()
            .help(saved ? "Yer işaretlerinde" : "Yer işareti ekle")
            .accessibilityLabel(saved ? "Yer işaretlerinde" : "Yer işareti ekle")
        }
    }
}

private extension View {
    func barMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}
