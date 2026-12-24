import AppKit

/// Yer işareti ve klasörlerin adını (yer işaretinde adresini de) soran pencere.
/// SwiftUI uyarısı "Tamam"dan önce kapanıp neyin düzenlendiğini unutabildiği için AppKit penceresi kullanılıyor.
struct BookmarkEditor {
    let alert = NSAlert()
    let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
    private(set) var addressField: NSTextField?

    init(title: String, button: String, name: String, url: URL? = nil) {
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Vazgeç")
        nameField.stringValue = name
        nameField.placeholderString = "Ad (boş bırakılabilir)"
        nameField.setAccessibilityLabel("Ad")
        if let url {
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            field.stringValue = url.absoluteString
            field.placeholderString = "Adres"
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
    var url: URL? {
        guard let text = addressField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = AddressParser.url(for: text, engine: .google), !url.absoluteString.hasPrefix(SearchEngine.google.prefix)
                || text.hasPrefix(SearchEngine.google.prefix) else { return nil }
        return url
    }

    private func ask() -> Bool { alert.runModal() == .alertFirstButtonReturn }

    // MARK: Kullanım

    /// `prepare` testlerde pencereye yazmak için kullanılır.
    static func newFolder(in store: BookmarkStore, prepare: (BookmarkEditor) -> Void = { _ in }) {
        let e = BookmarkEditor(title: "Yeni Klasör", button: "Oluştur", name: "")
        prepare(e)
        if e.ask() { store.add(.folder(e.name)) }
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

    static func addPage(of browser: Browser) {
        guard !browser.isTemporary, let url = browser.active.url else { return }
        let e = BookmarkEditor(title: "Yer İşareti Ekle", button: "Ekle", name: browser.active.displayTitle, url: url)
        if e.ask() { browser.bookmarks.add(.link(e.name, e.url ?? url)) }
    }
}
