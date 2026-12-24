import AppKit
import CoreImage
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct CustomizeTests {
    let u = URL(string: "https://example.com/a")!

    // MARK: Yer işareti taşıma

    @Test func movingBookmarks() throws {
        let file = JSONFile<[Bookmark]>(url: try Site([:])["yer.json"])
        let s = BookmarkStore(file: file)
        let a = Bookmark.link("a", u), b = Bookmark.link("b", u), c = Bookmark.link("c", u), x = Bookmark.link("x", u)
        let inner = Bookmark.folder("iç"), outer = Bookmark.folder("dış", [x, inner])
        for i in [a, b, c, outer] { s.add(i) }
        func bar() -> String { s.items.map(\.title).joined(separator: ",") }
        s.move(a.id, to: BookmarkTarget(index: 2)); #expect(bar() == "b,a,c,dış")
        s.move(c.id, to: BookmarkTarget(index: 0)); #expect(bar() == "c,b,a,dış")
        s.move(b.id, to: BookmarkTarget(index: 1)); #expect(bar() == "c,b,a,dış")
        s.move(b.id, to: BookmarkTarget(index: 2)); #expect(bar() == "c,b,a,dış")
        s.move(c.id, to: BookmarkTarget(index: 99)); #expect(bar() == "b,a,dış,c")
        // Klasöre girip çıkma
        s.move(a.id, to: BookmarkTarget(parent: outer.id)); #expect(bar() == "b,dış,c" && s.item(outer.id)?.children?.map(\.title) == ["x", "iç", "a"])
        s.move(b.id, to: BookmarkTarget(parent: inner.id)); #expect(s.location(of: b.id)?.parent == inner.id)
        s.move(x.id, to: BookmarkTarget(parent: outer.id, index: 3)); #expect(s.item(outer.id)?.children?.map(\.title) == ["iç", "a", "x"])
        s.move(b.id, to: BookmarkTarget(index: 0)); #expect(bar() == "b,dış,c")
        // Klasör kendisinin ya da alt klasörünün içine giremez; yer işareti klasör sayılmaz.
        #expect(!s.move(outer.id, to: BookmarkTarget(parent: outer.id)) && !s.move(outer.id, to: BookmarkTarget(parent: inner.id)))
        #expect(!s.move(a.id, to: BookmarkTarget(parent: b.id)) && !s.move(UUID(), to: BookmarkTarget(index: 0)))
        #expect(s.move(inner.id, to: BookmarkTarget(index: 1)) && bar() == "b,iç,dış,c")
        #expect(s.items.reduce(0) { $0 + $1.linkCount } == 4 && BookmarkStore(file: file).items == s.items)
    }

    @Test func dropPlaces() {
        let s = BookmarkStore(), link = Bookmark.link("a", u), f = Bookmark.folder("f", [.link("x", u)])
        s.add(link); s.add(f)
        #expect(BookmarkTarget.at(0.3, over: link, in: s) == BookmarkTarget(index: 0) && BookmarkTarget.at(0.7, over: link, in: s) == BookmarkTarget(index: 1))
        #expect(BookmarkTarget.at(0.1, over: f, in: s) == BookmarkTarget(index: 1) && BookmarkTarget.at(0.5, over: f, in: s) == BookmarkTarget(parent: f.id))
        #expect(BookmarkTarget.at(0.9, over: f, in: s) == BookmarkTarget(index: 2))
        #expect(BookmarkTarget.at(0.9, over: f.children![0], in: s) == BookmarkTarget(parent: f.id, index: 1))
        #expect(FolderList.rows(s.items, expanded: []).count == 2 && FolderList.rows(s.items, expanded: [f.id]).map(\.depth) == [0, 0, 1])
    }

    // MARK: QR

    private func read(_ image: NSImage) -> String? {
        let cg = NSImage(size: NSSize(width: 600, height: 600), flipped: false) { r in
            NSColor.white.setFill(); r.fill(); image.draw(in: r); return true
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let d = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])!
        return (d.features(in: CIImage(cgImage: cg)).first as? CIQRCodeFeature)?.messageString
    }

    @Test(arguments: QRCode.Shape.allCases) func qrCanBeRead(_ shape: QRCode.Shape) throws {
        let link = "https://example.com/yol?ad=çğş&sayfa=2"
        let logo = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        for logo in [nil, logo] {
            for clear in [false, true] {
                let code = QRCode(text: link, color: "#6D28D9", shape: shape, isTransparent: clear, logo: logo)
                let image = try #require(code.image())
                #expect(read(image) == link && image.size.width >= 1024)
                let svg = try #require(code.svg()), drawn = try #require(NSImage(data: Data(svg.utf8)))
                #expect(read(drawn) == link, "svg \(shape)")
            }
        }
    }

    @Test func qrLimitsAndFiles() throws {
        #expect(QRCode(text: "").image() == nil && QRCode(text: String(repeating: "a", count: 5000)).image() == nil)
        #expect(QRCode.isReadable("#101014") && QRCode.isReadable("#C2410C") && !QRCode.isReadable("#FFE066"))
        #expect(QRPanel.colors.allSatisfy(QRCode.isReadable))
        let folder = try Site([:])["x"].deletingLastPathComponent()
        let one = try QRPanel.write(Data([1]), name: "QR a.com.png", in: folder), two = try QRPanel.write(Data([2]), name: "QR a.com.png", in: folder)
        #expect(one != two && FileManager.default.fileExists(atPath: one.path) && FileManager.default.fileExists(atPath: two.path))
    }

    // MARK: Çubuk ve yeni sekme

    @Test func barPlaces() {
        var p = Preferences()
        func place(_ s: String) -> Preferences.BarPlace { p.barPlace(of: URL(string: s)) }
        #expect(p.barPlace(of: nil) == .newTab)
        #expect(place("https://www.google.com/search?q=swift&hl=tr") == .search && place("https://yandex.com.tr/search/?text=a") == .search && place("https://duckduckgo.com/?q=a") == .search)
        #expect(place("https://duckduckgo.com/") == .sites && place("https://www.google.com/maps?q=a") == .sites && place("https://example.com/search?q=a") == .sites)
        p.newTab = .custom; p.customPage = "example.com"
        #expect(p.barPlace(of: p.newTabURL) == .newTab)
        let b = Browser()
        b.toggleBookmarkBar(); #expect(!b.showsBookmarkBar && b.settings.values.barPlaces == [.search, .sites])
        b.active.load(u); #expect(b.showsBookmarkBar)
        b.toggleBookmarkBar(); #expect(b.settings.values.barPlaces == [.search])
        #expect(!Browser(isTemporary: true).showsBookmarkBar)
    }

    @Test func startDesignIsSaved() throws {
        let site = try Site([:]), file = JSONFile<StartDesign>(url: site["yeni.json"]), marks = JSONFile<[Bookmark]>(url: site["fav.json"])
        let s = StartStore(file: file, favorites: BookmarkStore(file: marks))
        s.design.color = "#1E3A5F"; s.design.showsBookmarks = false; s.design.cardSize = .large
        s.favorites.add(.link("A", u))
        let again = StartStore(file: file, favorites: BookmarkStore(file: marks))
        #expect(again.design == s.design && again.favorites.items == s.favorites.items)
        try Data(#"{"cardSize":"dev","color":5,"showsTitle":false}"#.utf8).write(to: file.url)
        let odd = StartStore(file: file).design
        #expect(odd.cardSize == .medium && odd.color == nil && !odd.showsTitle && odd.showsFavorites)
    }

    // MARK: Kopyalama

    @Test func copyUnlock() async throws {
        let s = try await Server(18771, try Site(["a.html": """
            <title>a</title><body style="user-select:none;-webkit-user-select:none" oncopy="return false" oncontextmenu="return false" onselectstart="return false">
            <p id=p>Metin</p><button id=b>Düğme</button>
            <script>document.addEventListener('copy', e => e.preventDefault(), true);
            document.addEventListener('mousedown', e => { if (e.target.id === 'p') e.preventDefault(); else window.pressed = true; });
            document.addEventListener('keydown', e => e.preventDefault());
            window.test = () => { window.pressed = false; const p = document.getElementById('p'), b = document.getElementById('b');
              const go = (t, type, C = Event, o = {}) => t.dispatchEvent(new C(type, { bubbles: true, cancelable: true, composed: true, ...o }));
              const r = [go(p, 'copy'), go(p, 'contextmenu'), go(p, 'selectstart'), go(p, 'mousedown', MouseEvent), go(p, 'keydown', KeyboardEvent, { key: 'c', metaKey: true })];
              const other = go(p, 'keydown', KeyboardEvent, { key: 'k', metaKey: true }); go(b, 'mousedown', MouseEvent);
              return [r.every(x => x), r.some(x => x), other, window.pressed, getComputedStyle(p).webkitUserSelect].join(); };</script>
            """]))
        let settings = AppSettings(), b = Browser(settings: settings), t = b.active
        func load() async throws { t.load(s["/a.html"]); try await eventually("yüklendi") { t.title == "a" && !t.isLoading } }
        func state() async throws -> String { try await t.webView!.evaluateJavaScript("test()") as? String ?? "" }
        let blocked = "false,false,false,true,none", free = "true,true,false,true,text"
        try await load(); #expect(try await state() == blocked)
        b.toggleCopyUnlock(); #expect(settings.values.copySites == ["127.0.0.1:18771"])
        b.copyUnlockChanged(); try await eventually("yenilemeden açıldı") { try await state() == free }
        t.reload(); try await Task.sleep(for: .milliseconds(500)); #expect(try await state() == free)
        b.toggleCopyUnlock(); b.copyUnlockChanged(); try await eventually("kapandı") { try await state() == blocked }
        settings.values.unlocksCopyEverywhere = true; b.copyUnlockChanged()
        t.reload(); try await Task.sleep(for: .milliseconds(500)); #expect(try await state() == free)
    }
}
