import AppKit
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct TabTests {
    @Test func openCloseSelect() {
        let b = Browser(); let a = b.active
        let c = b.newTab(url: URL(string: "about:blank"))
        #expect(b.active === c)
        b.select(a)
        let d = b.newTab()                      // seçili sekmenin yanına açılır
        #expect(b.tabs.map(\.id) == [a.id, d.id, c.id])
        b.close(d)
        #expect(b.active === c)
        b.close(c)
        #expect(b.active === a)
        b.close(a)                              // son sekme kapanınca boş sekme kalır
        #expect(b.tabs.count == 1 && b.active !== a && b.active.url == nil)
    }

    @Test func reopensClosedTabsWithTheirHistory() async throws {
        let site = try Site(["a.html": "<title>A</title>", "b.html": "<title>B</title>", "c.html": "<title>C</title>"])
        let server = try await PageServer(["/bir": "<title>Bir</title>", "/iki": "<title>İki</title>"]), b = Browser()
        b.active.load(site["a.html"])
        let web = b.newTab(url: server["/bir"]), last = b.newTab(url: site["c.html"])
        try await eventually("bir") { web.title == "Bir" && !web.isLoading && last.title == "C" }
        web.load(server["/iki"])
        try await eventually("iki") { web.title == "İki" && !web.isLoading && web.canGoBack }

        b.close(web); b.close(last)
        #expect(b.tabs.count == 1)
        b.newTab(); b.close(b.active)                            // boş sekme hatırlanmaz
        b.restore(try #require(b.closed.takeLast()))
        #expect(b.active.url == site["c.html"])                  // en son kapanan önce gelir
        b.restore(try #require(b.closed.takeLast()))
        #expect(b.tabs.map(\.url) == [site["a.html"], server["/iki"], site["c.html"]] && b.active === b.tabs[1] && b.closed.isEmpty)
        try await eventually("geri açıldı") { b.active.title == "İki" && b.active.canGoBack && !b.active.isLoading }
        b.active.goBack()
        try await eventually("önceki sayfa") { b.active.title == "Bir" }

        // Son sekme kapanınca kalan boş sekmenin yerine geçer.
        for t in b.tabs.dropFirst() { b.close(t) }
        b.close(b.active)
        b.restore(try #require(b.closed.takeLast()))
        #expect(b.tabs.map(\.url) == [site["a.html"]])

        b.close(b.active)
        b.clearHistory()
        #expect(b.closed.isEmpty)
        let secret = Browser(isTemporary: true)
        secret.newTab(url: site["a.html"])
        secret.close(secret.active)
        #expect(secret.closed.isEmpty)
    }

    @Test func reopensAClosedGroupTogether() throws {
        let b = Browser(), pages = ["bir", "iki", "uc"].map { URL(string: "wox://sorgu/\($0).com")! }
        b.active.load(pages[0])
        let t = b.newTab(url: pages[1])
        b.startGroup(with: t)
        let id = try #require(t.groupID)
        b.edit(id) { $0.name = "İş" }
        b.newTab(url: pages[2])
        let before = b.tabs.map(\.url)
        b.closeGroup(id)
        #expect(b.tabs.map(\.url) == [pages[0]] && b.groups.isEmpty && b.closed.entries.count == 1)
        b.restore(try #require(b.closed.takeLast()))
        #expect(b.tabs.map(\.url) == before && b.groups.map(\.name) == ["İş"] && b.tabs(in: id).count == 2)
    }

    @Test func moveClampsAndNeighborsWrap() {
        let b = Browser(); let t0 = b.active; let t1 = b.newTab(); let t2 = b.newTab()
        b.place(t0, at: 99, in: nil); #expect(b.tabs.map(\.id) == [t1.id, t2.id, t0.id])
        b.place(t0, at: -5, in: nil); #expect(b.tabs.map(\.id) == [t0.id, t1.id, t2.id])
        #expect(b.active === t2)
        b.selectNeighbor(1); #expect(b.active === t0)
        b.selectNeighbor(-1); #expect(b.active === t2)
    }

    @Test func newWindowLinkOpensTab() async throws {
        let site = try Site(["a.html": "<title>A</title><a id=l target=_blank href=b.html>b</a>", "b.html": "<title>B</title>"])
        let b = Browser(); let a = b.active
        a.load(site["a.html"])
        try await eventually("A") { a.title == "A" && !a.isLoading }
        _ = try await a.webView!.evaluateJavaScript("document.getElementById('l').click()")
        try await eventually("B yeni sekmede") { b.tabs.count == 2 && b.active.title == "B" }
        #expect(a.title == "A")
    }

    @Test func closingFreesWebView() async throws {
        let b = Browser(); _ = host(b)
        let site = try Site(["a.html": "<title>A</title>"])
        let t = b.newTab(url: site["a.html"])
        try await eventually("yüklendi") { t.title == "A" }
        weak let w = t.webView
        #expect(w != nil)
        b.close(t)
        try await eventually("WKWebView bellekten çıktı") { w == nil }
    }

    /// Sekme değişince doğru sayfa, alanı tam kaplayarak ve en üstte görünmeli.
    @Test func switchingShowsRightPage() async throws {
        let site = try Site(["k.html": "<title>K</title>", "y.html": "<title>Y</title>"])
        let b = Browser(); let w = host(b); defer { w.close() }
        let k = b.active; k.load(site["k.html"])
        let y = b.newTab(url: site["y.html"])
        try await eventually("yüklendi") { k.title == "K" && y.title == "Y" }
        for tab in [k, y, k] {
            b.select(tab)
            let page = tab.webView!
            try await eventually("yerleşti") { page.window === w && page.frame.height > 500 && page.frame.width == 1000 }
            let center = page.convert(NSPoint(x: 500, y: 200), to: nil)
            let hit = w.contentView!.hitTest(w.contentView!.superview!.convert(center, from: nil))
            #expect(hit?.isDescendant(of: page) == true)
            #expect((tab === k ? y : k).webView?.window == nil)
        }
    }

    /// Gerçek fare olaylarıyla sürükleyerek sıralama.
    @Test func dragReorders() async throws {
        let b = Browser(); let t0 = b.active; let t1 = b.newTab(); let t2 = b.newTab()
        let w = host(b)
        try await eventually("sekmeler yerleşti") { areas(w).count == 3 && areas(w)[0].frame.width > 100 }
        let first = areas(w)[0]
        let p = first.convert(NSPoint(x: 40, y: 10), to: nil)
        // Pencereden vuruş testi: tıklama gerçekten sekme alanına düşüyor mu?
        #expect(w.contentView?.hitTest(w.contentView!.superview!.convert(p, from: nil)) === first)

        first.mouseDown(with: mouse(.leftMouseDown, p, w))
        #expect(b.active === t0)
        for dx in stride(from: 20.0, through: 440, by: 60) {
            first.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: p.x + dx, y: p.y), w))
            try await Task.sleep(for: .milliseconds(15))
        }
        first.mouseUp(with: mouse(.leftMouseUp, p, w))
        #expect(b.tabs.map(\.id) == [t1.id, t2.id, t0.id])
        #expect(!first.mouseDownCanMoveWindow)
    }

    /// Gerçek fare olaylarıyla: sekme gruba girer, çıkar; başlığa tıklayınca grup daralır.
    @Test func dragIntoAndOutOfGroup() async throws {
        let b = Browser(); let t0 = b.active; let t1 = b.newTab(); let t2 = b.newTab()
        let g = b.makeGroup(with: t0, name: "İş"); b.move(t1, toGroup: g)
        let w = host(b); defer { w.close() }
        try await eventually("yerleşti") { areas(w).count == 4 && areas(w)[1].frame.width > 100 }
        func drag(_ area: TabMouseArea.Area, _ dx: CGFloat) async throws {
            let p = area.convert(NSPoint(x: 10, y: 10), to: nil)
            area.mouseDown(with: mouse(.leftMouseDown, p, w))
            for i in 1...8 {
                area.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: p.x + dx * CGFloat(i) / 8, y: p.y), w))
                try await Task.sleep(for: .milliseconds(15))
            }
            area.mouseUp(with: mouse(.leftMouseUp, p, w))
            // Yerine kayma animasyonu bitsin; yoğun makinede sabit bir süre yetmeyebilir.
            var last: [CGRect] = [], still = 0
            try await eventually("sekmeler durdu") {
                let now = areas(w).map { $0.convert($0.bounds, to: nil) }
                still = now == last ? still + 1 : 0
                last = now
                return still >= 10
            }
        }
        try await drag(areas(w)[3], -90)
        #expect(t2.groupID == g && b.tabs.map(\.id) == [t0.id, t1.id, t2.id])
        try await drag(areas(w)[3], 90)
        #expect(t2.groupID == nil && b.tabs.map(\.id) == [t0.id, t1.id, t2.id])
        try await drag(areas(w)[0], 260)                     // başlık bütün grubu taşır
        #expect(b.tabs.map(\.id) == [t2.id, t0.id, t1.id] && t0.groupID == g && t1.groupID == g)
        let chip = areas(w)[1], p = chip.convert(NSPoint(x: 5, y: 10), to: nil)
        b.select(t1)
        chip.mouseDown(with: mouse(.leftMouseDown, p, w)); chip.mouseUp(with: mouse(.leftMouseUp, p, w))
        #expect(b.group(g)?.isCollapsed == true && b.active === t2)
        try await eventually("sekmeler gizlendi") { areas(w).count == 2 }
    }

    /// Fare sekmenin üstündeyken ve sürükleme sürerken macOS pencereyi taşıyamamalı; sonra yine taşınabilmeli.
    @Test func windowStaysPutWhileDraggingTabs() async throws {
        let b = Browser(); b.newTab(); let last = b.newTab()
        let w = host(b); defer { w.close() }
        try await eventually("yerleşti") { areas(w).count == 3 && areas(w)[0].frame.width > 100 }
        let a = areas(w), p = a[0].convert(NSPoint(x: 40, y: 10), to: nil), e = mouse(.mouseMoved, p, w)
        #expect(w.isMovable && a.allSatisfy { v in v.trackingAreas.contains { $0.owner === v } })
        a[0].mouseEntered(with: e); #expect(!w.isMovable)
        a[1].mouseEntered(with: e); a[0].mouseExited(with: e); #expect(!w.isMovable)   // yandaki sekmeye geçiş
        a[1].mouseExited(with: e); #expect(w.isMovable)
        a[0].mouseDown(with: mouse(.leftMouseDown, p, w))
        a[0].mouseEntered(with: e); a[0].mouseExited(with: e)                          // sekme kayarken fare dışarı taşabilir
        a[0].mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: p.x + 200, y: p.y), w))
        #expect(!w.isMovable)
        a[0].mouseUp(with: mouse(.leftMouseUp, p, w)); #expect(w.isMovable)
        a[2].mouseEntered(with: e); b.close(last)                                      // üstündeyken kapanan sekme
        try await eventually("serbest kaldı") { w.isMovable }
    }

    private func areas(_ w: NSWindow) -> [TabMouseArea.Area] {
        func all(_ v: NSView) -> [TabMouseArea.Area] { ((v as? TabMouseArea.Area).map { [$0] } ?? []) + v.subviews.flatMap(all) }
        return all(w.contentView!).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    private func mouse(_ type: NSEvent.EventType, _ p: NSPoint, _ w: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
}
