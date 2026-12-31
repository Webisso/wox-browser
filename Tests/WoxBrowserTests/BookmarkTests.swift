import AppKit
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct BookmarkTests {
    let u = URL(string: "https://example.com/a")!, v = URL(string: "https://example.com/b")!

    @Test func editAndPersist() throws {
        let file = JSONFile<[Bookmark]>(url: try Site([:])["yer.json"])
        let s = BookmarkStore(file: file)
        let inner = Bookmark.folder("İç"), outer = Bookmark.folder("Dış", [inner])
        s.add(outer); s.add(.link("A", u), to: inner.id); s.add(.link("B", v))
        #expect(s.contains(u) && s.contains(v))
        #expect(s.folders.map(\.path) == ["Dış", "Dış / İç"])
        s.rename(inner.id, to: "Yeni")
        #expect(s.items[0].children?[0].title == "Yeni")
        #expect(BookmarkStore(file: file).items == s.items)     // yeniden açınca aynısı
        s.remove(url: u); #expect(!s.contains(u) && s.items.count == 2)
        s.remove(outer.id); #expect(BookmarkStore(file: file).items.map(\.title) == ["B"])
    }

    /// Adı değiştirme, tamamen silme ve adres düzenleme.
    @Test func editorSavesNameAndAddress() throws {
        let s = BookmarkStore(), folder = Bookmark.folder("Eski"), link = Bookmark.link("A", u)
        s.add(folder); s.add(link)
        let f = BookmarkEditor(title: "", button: "Kaydet", name: folder.title)
        #expect(f.name == "Eski" && f.addressField == nil)
        f.nameField.stringValue = " İş "
        f.apply(to: folder, in: s)
        #expect(s.items[0].title == "İş")
        let l = BookmarkEditor(title: "", button: "Kaydet", name: "A", url: u)
        l.nameField.stringValue = ""; l.addressField?.stringValue = "example.com/b"
        l.apply(to: link, in: s)
        #expect(s.items[1].title.isEmpty && s.items[1].url == v && s.items[1].displayName == "example.com")
        // Adsız öğe metin görünümünde de simgesiyle yer kaplar
        #expect(BookmarkBar.width(of: s.items[1], style: .text) == 30)
        l.addressField?.stringValue = "bu bir adres değil"
        l.apply(to: link, in: s)
        #expect(s.items[1].url == v)
        f.nameField.stringValue = ""
        f.apply(to: folder, in: s)
        #expect(s.items[0].title.isEmpty && s.folders[0].path == "Adsız klasör")
    }

    /// Gerçek pencere: klavyeden yazılır gibi yazılıp düğmeye basılır. Pencere saydamdır, ekranda görünmez.
    /// Kapanan pencere test programının döngüsünü de durdurduğu için build.sh bunu ayrı süreçte çalıştırır.
    private func type(_ text: String, button: Int) -> (BookmarkEditor) -> Void {
        { e in
            e.alert.window.alphaValue = 0
            let timer = Timer(timeInterval: 0.05, repeats: false) { _ in
                MainActor.assumeIsolated {
                    #expect(e.alert.window.firstResponder === e.nameField.currentEditor())
                    let editor = e.nameField.currentEditor() as? NSTextView
                    editor?.selectAll(nil)
                    editor?.insertText(text, replacementRange: editor!.selectedRange())
                    e.alert.buttons[button].performClick(nil)
                    // Zamanlayıcıdan basılan düğme pencereyi ancak sonraki olayda kapatır.
                    NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                                       windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
                }
            }
            RunLoop.main.add(timer, forMode: .modalPanel)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOX_DIALOG"] != nil)) func editorDialog() {
        let s = BookmarkStore()
        BookmarkEditor.newFolder(in: s, prepare: type("İş Klasörü", button: 0))
        #expect(s.items.map(\.title) == ["İş Klasörü"])
        BookmarkEditor.newFolder(in: s, prepare: type("Vazgeçilen", button: 1))
        #expect(s.items.count == 1)
        BookmarkEditor.edit(s.items[0], in: s, prepare: type("Ev", button: 0))
        #expect(s.items[0].title == "Ev")
        s.add(.link("Uzun ad", u))
        BookmarkEditor.edit(s.items[1], in: s, prepare: type("", button: 0))
        #expect(s.items[1].title.isEmpty && s.items[1].url == u)
    }

    /// Sayfa eklenirken ad dolu gelir; ikinci kez eklemek aynı öğeyi düzenler.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOX_DIALOG"] != nil)) func addPageDialog() {
        let b = Browser(); b.active.load(u)
        BookmarkEditor.addPage(of: b) { e in #expect(e.name == "example.com"); type("Vazgeçilen", button: 1)(e) }
        #expect(b.bookmarks.items.isEmpty)
        BookmarkEditor.addPage(of: b, prepare: type("Örnek", button: 0))
        BookmarkEditor.addPage(of: b) { e in #expect(e.name == "Örnek"); type("Yeni ad", button: 0)(e) }
        #expect(b.bookmarks.items.map(\.title) == ["Yeni ad"] && b.bookmarks.items[0].url == u)
        BookmarkEditor.addPageToFavorites(of: b, prepare: type("Fav", button: 0))
        #expect(b.start.favorites.items.map(\.title) == ["Fav"])
    }

    /// Klasör alt klasörleriyle, sırası bozulmadan arka planda açılır; çok sekme önce sorulur.
    @Test func openAll() {
        func page(_ i: Int) -> URL { URL(string: "about:blank#\(i)")! }
        let b = Browser(), first = b.active.id
        let f = Bookmark.folder("K", [.link("0", page(0)), .folder("İç", [.link("1", page(1))]), .folder("Boş"), .link("2", page(2))])
        #expect(f.links == [page(0), page(1), page(2)] && Bookmark.folder("Boş").links.isEmpty)
        BookmarkEditor.openAll(f, in: b) { _ in Issue.record("az sekme sorulmaz"); return false }
        #expect(b.tabs.dropFirst().map(\.url) == f.links && b.active.id == first)
        let many = Bookmark.folder("Çok", (0...BookmarkEditor.openAllLimit).map { .link("", page($0)) })
        BookmarkEditor.openAll(many, in: b) { n in #expect(n == BookmarkEditor.openAllLimit + 1); return false }
        #expect(b.tabs.count == 4)
        BookmarkEditor.openAll(many, in: b) { _ in true }
        #expect(b.tabs.count == 4 + many.links.count)
    }

    @Test func overflow() {
        let items = (0..<20).map { Bookmark.link("Yer işareti \($0)", u) }
        let one = BookmarkBar.width(of: items[0]) + BookmarkBar.spacing
        #expect(BookmarkBar.visibleCount(items, width: 100_000) == 20)
        #expect(BookmarkBar.visibleCount(items, width: one * 3) == 2)   // » için yer ayrılır
        #expect(BookmarkBar.visibleCount(items, width: 10) == 0)
        #expect(BookmarkBar.width(of: .link(String(repeating: "uzun ", count: 50), u)) == 180)
    }
}
