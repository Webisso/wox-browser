import AppKit
import SwiftUI

/// Chrome tarzı yer işareti çubuğu: klasörler açılır menüdür, sığmayanlar » menüsüne gider.
struct BookmarkBar: View {
    @Environment(Browser.self) private var browser
    @State private var prompt: Prompt?
    @State private var promptText = ""
    @State private var deleting: Bookmark?

    private enum Prompt { case rename(Bookmark), newFolder }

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
                Spacer(minLength: 0)
                if visible < items.count {
                    Menu { BookmarkMenu(items: Array(items.dropFirst(visible))) } label: {
                        Image(systemName: "chevron.right.2").font(.system(size: 11))
                            .frame(width: Self.overflowWidth, height: 24).contentShape(.rect)
                    }
                    .barMenu()
                    .help("Diğer yer işaretleri")
                    .accessibilityLabel("Diğer yer işaretleri")
                }
            }
            .padding(.horizontal, 8)
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(.rect)
            .contextMenu {
                Button("Yeni Klasör…") { ask(.newFolder, "") }
                Divider()
                BarStylePicker(settings: browser.settings)
                Button("Çubuğu Gizle") { browser.settings.values.showsBookmarkBar = false }
            }
        }
        .frame(height: 30)
        .alert(promptTitle, isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
            TextField("Ad", text: $promptText)
            Button("Tamam", action: submitPrompt)
            Button("Vazgeç", role: .cancel) {}
        }
        .confirmationDialog(
            "“\(deleting?.title ?? "")” silinsin mi?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { b in
            Button("Sil", role: .destructive) { browser.bookmarks.remove(b.id) }
            Button("Vazgeç", role: .cancel) {}
        } message: { b in
            Text("İçindeki \(b.linkCount) yer işareti de silinecek.")
        }
    }

    @ViewBuilder private func item(_ b: Bookmark, _ style: Preferences.BarStyle) -> some View {
        if let children = b.children {
            Menu { BookmarkMenu(items: children) } label: { BarLabel(bookmark: b, style: style) }
                .barMenu()
                .frame(width: Self.width(of: b, style: style))
                .help(b.title)
                .accessibilityLabel(b.title)
                .contextMenu { editItems(b) }
        } else if let url = b.url {
            Button { browser.open(bookmark: url) } label: { BarLabel(bookmark: b, style: style) }
                .buttonStyle(.plain)
                .frame(width: Self.width(of: b, style: style))
                .accessibilityLabel(b.title)
                .help("\(b.title)\n\(url.absoluteString)")
                .contextMenu {
                    Button("Yeni Sekmede Aç") { browser.newTab(url: url) }
                    Divider()
                    editItems(b)
                }
        }
    }

    @ViewBuilder private func editItems(_ b: Bookmark) -> some View {
        if b.isFolder { FolderColorMenu(folder: b, store: browser.bookmarks) }
        Button("Yeniden Adlandır…") { ask(.rename(b), b.title) }
        Button("Sil") {
            if b.linkCount > 0, b.isFolder { deleting = b } else { browser.bookmarks.remove(b.id) }
        }
        Divider()
        Button("Yeni Klasör…") { ask(.newFolder, "") }
    }

    // MARK: Ad sorma

    private var promptTitle: String {
        if case .rename = prompt { "Yeniden Adlandır" } else { "Yeni Klasör" }
    }

    private func ask(_ p: Prompt, _ text: String) {
        promptText = text
        prompt = p
    }

    private func submitPrompt() {
        let text = promptText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        switch prompt {
        case .rename(let b): browser.bookmarks.rename(b.id, to: text)
        case .newFolder: browser.bookmarks.add(.folder(text))
        case nil: break
        }
    }

    // MARK: Yerleşim

    static let spacing: CGFloat = 2
    static let overflowWidth: CGFloat = 26
    private static let font = NSFont.systemFont(ofSize: 12)

    static func width(of b: Bookmark, style: Preferences.BarStyle = .both) -> CGFloat {
        if style == .icon { return 30 }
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

    var body: some View {
        Picker("Yer İşareti Görünümü", selection: $settings.values.barStyle) {
            Text("İkon ve metin").tag(Preferences.BarStyle.both)
            Text("Yalnızca ikon").tag(Preferences.BarStyle.icon)
            Text("Yalnızca metin").tag(Preferences.BarStyle.text)
        }
    }
}

/// Klasörün içeriği; alt klasörler iç içe menü olur.
struct BookmarkMenu: View {
    let items: [Bookmark]
    @Environment(Browser.self) private var browser

    var body: some View {
        if items.isEmpty { Text("(Boş)") }
        ForEach(items) { b in
            if let children = b.children {
                Menu { BookmarkMenu(items: children) } label: {
                    Label { Text(short(b.title)) } icon: { FolderColor.menuImage(b.color == nil ? "folder" : "folder.fill", b.color) }
                }
            } else if let url = b.url {
                Button(short(b.title)) { browser.open(bookmark: url) }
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
            Menu {
                if saved {
                    Button("Yer İşaretini Sil") { browser.bookmarks.remove(url: url) }
                } else {
                    Button("Çubuğa Ekle") { browser.bookmarkActivePage() }
                    let folders = browser.bookmarks.folders
                    if !folders.isEmpty {
                        Menu("Klasöre Ekle") {
                            ForEach(folders) { f in
                                Button(f.path) { browser.bookmarkActivePage(in: f.id) }
                            }
                        }
                    }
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
