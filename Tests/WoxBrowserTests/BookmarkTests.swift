import Foundation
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

    @Test func overflow() {
        let items = (0..<20).map { Bookmark.link("Yer işareti \($0)", u) }
        let one = BookmarkBar.width(of: items[0]) + BookmarkBar.spacing
        #expect(BookmarkBar.visibleCount(items, width: 100_000) == 20)
        #expect(BookmarkBar.visibleCount(items, width: one * 3) == 2)   // » için yer ayrılır
        #expect(BookmarkBar.visibleCount(items, width: 10) == 0)
        #expect(BookmarkBar.width(of: .link(String(repeating: "uzun ", count: 50), u)) == 180)
    }

    @Test func bookmarkPageOnce() {
        let b = Browser(); b.active.load(u)
        b.bookmarkActivePage(); b.bookmarkActivePage()
        #expect(b.bookmarks.items.count == 1)
    }
}
