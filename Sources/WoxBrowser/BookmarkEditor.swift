import AppKit

/// Yer işareti ve klasörlerin adını (yer işaretinde adresini de) soran pencere.
/// SwiftUI uyarısı "Tamam"dan önce kapanıp neyin düzenlendiğini unutabildiği için AppKit penceresi kullanılıyor.
struct BookmarkEditor {
    let alert = NSAlert()
    let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
    private(set) var addressField: NSTextField?

    init(title: String, button: String, name: String, url: URL? = nil, asksAddress: Bool = false) {
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Vazgeç")
        nameField.stringValue = name
        nameField.placeholderString = "Ad (boş bırakılabilir)"
        nameField.setAccessibilityLabel("Ad")
        if url != nil || asksAddress {
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            field.stringValue = url?.absoluteString ?? ""
            field.placeholderString = url == nil ? "Adres (ornek.com)" : "Adres"
            field.setAccessibilityLabel("Adres")
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
            nameField.setFrameOrigin(NSPoint(x: 0, y: 32))
            let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 56))
            box.addSubview(nameField)
            box.addSubview(field)
            nameField.nextKeyView = field
            addressField = field
            alert.accessoryView = box
        } else {
            alert.accessoryView = nameField
        }
        alert.window.initialFirstResponder = nameField
    }

    var name: String { nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Yazılan geçerli bir adres değilse nil.
    var url: URL? { addressField.flatMap { Self.address($0.stringValue) } }

    static func address(_ typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = AddressParser.url(for: text, engine: .google), !url.absoluteString.hasPrefix(SearchEngine.google.prefix)
                || text.hasPrefix(SearchEngine.google.prefix) else { return nil }
        return url
    }

    private func ask() -> Bool { alert.runModal() == .alertFirstButtonReturn }

    // MARK: Kullanım

    /// `prepare` testlerde pencereye yazmak için kullanılır.
    static func newFolder(in store: BookmarkStore, parent: Bookmark.ID? = nil, prepare: (BookmarkEditor) -> Void = { _ in }) {
        let e = BookmarkEditor(title: "Yeni Klasör", button: "Oluştur", name: "")
        prepare(e)
        if e.ask() { store.add(.folder(e.name), to: parent) }
    }

    static func newLink(in store: BookmarkStore, parent: Bookmark.ID?) {
        let e = BookmarkEditor(title: "Yer İşareti Ekle", button: "Ekle", name: "", asksAddress: true)
        while e.ask() {
            if let url = e.url { return store.add(.link(e.name, url), to: parent) }
            NSSound.beep()
            e.alert.informativeText = "Geçerli bir adres yaz, örneğin ornek.com"
        }
    }

    static func edit(_ b: Bookmark, in store: BookmarkStore, prepare: (BookmarkEditor) -> Void = { _ in }) {
        let e = BookmarkEditor(title: b.isFolder ? "Klasörü Yeniden Adlandır" : "Yer İşaretini Düzenle", button: "Kaydet", name: b.title, url: b.url)
        prepare(e)
        if e.ask() { e.apply(to: b, in: store) }
    }

    func apply(to b: Bookmark, in store: BookmarkStore) {
        store.rename(b.id, to: name)
        // Geçersiz adres eskisini bozmasın.
        if let url, url != b.url { store.setURL(b.id, url) }
    }

    /// Dolu klasör silinmeden önce sorar.
    static func delete(_ b: Bookmark, in store: BookmarkStore) {
        if b.isFolder, b.linkCount > 0 {
            let a = NSAlert()
            a.messageText = "“\(b.displayName)” silinsin mi?"
            a.informativeText = "İçindeki \(b.linkCount) yer işareti de silinecek."
            a.addButton(withTitle: "Sil").hasDestructiveAction = true
            a.addButton(withTitle: "Vazgeç")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        store.remove(b.id)
    }

    /// Seçilenleri siler; geri alınamadığı için birden çoksa ya da dolu klasör varsa sorar.
    static func delete(_ ids: Set<Bookmark.ID>, in store: BookmarkStore) {
        let list = ids.compactMap(store.item)
        if list.count == 1 { return delete(list[0], in: store) }
        guard !list.isEmpty else { return }
        let a = NSAlert()
        a.messageText = "\(list.count) öğe silinsin mi?"
        if list.contains(where: { $0.isFolder && $0.linkCount > 0 }) { a.informativeText = "Seçilen klasörlerin içindekiler de silinecek." }
        a.addButton(withTitle: "Sil").hasDestructiveAction = true
        a.addButton(withTitle: "Vazgeç")
        if a.runModal() == .alertFirstButtonReturn { store.remove(ids) }
    }

    /// Yeni sekmeye favori kartı ekler; adres geçersizse yeniden sorar.
    static func newFavorite(in browser: Browser) {
        let e = BookmarkEditor(title: "Favori Ekle", button: "Ekle", name: "", asksAddress: true)
        e.alert.window.initialFirstResponder = e.addressField
        while e.ask() {
            if let url = e.url {
                browser.start.favorites.add(.link(e.name, url))
                Task { await browser.favicons.fetch(nil, for: url) }
                return
            }
            NSSound.beep()
            e.alert.informativeText = "Geçerli bir adres yaz, örneğin ornek.com"
        }
    }

    static func addPage(of browser: Browser) {
        guard !browser.isTemporary, let url = browser.active.url else { return }
        let e = BookmarkEditor(title: "Yer İşareti Ekle", button: "Ekle", name: browser.active.displayTitle, url: url)
        if e.ask() { browser.bookmarks.add(.link(e.name, e.url ?? url)) }
    }
}
