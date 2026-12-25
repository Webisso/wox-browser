import AppKit
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct TabGroupTests {
    private func browser(_ n: Int, file: JSONFile<Session>? = nil) -> (Browser, [Tab]) {
        let b = Browser(sessionFile: file)
        for _ in 1..<n { b.newTab() }
        return (b, b.tabs)
    }

    @Test func membersStayTogether() {
        let (b, t) = browser(5)
        let g = b.makeGroup(with: t[0], name: "İş")
        b.move(t[3], toGroup: g)
        #expect(b.tabs.map(\.id) == [t[0], t[3], t[1], t[2], t[4]].map(\.id))
        b.place(t[4], at: 1, in: nil)                         // grubun ortasına grupsuz sekme giremez
        #expect(b.tabs.map(\.id) == [t[0], t[3], t[4], t[1], t[2]].map(\.id))
        b.move(t[0], toGroup: nil)
        #expect(b.tabs.first === t[3] && b.tabs[1] === t[0] && t[0].groupID == nil)
        let h = b.makeGroup(with: t[3])                       // boşalan grup silinir
        #expect(b.groups.map(\.id) == [h])
        b.ungroup(h)
        #expect(b.groups.isEmpty && b.tabs.count == 5)
    }

    @Test func leavingMiddleOfGroupIntoNewGroup() {
        let (b, t) = browser(3)
        let g = b.makeGroup(with: t[0]); b.move(t[1], toGroup: g); b.move(t[2], toGroup: g)
        let h = b.makeGroup(with: t[1])
        #expect(b.tabs.map(\.groupID) == [g, g, h] && b.tabs[2] === t[1])
        #expect(b.group(g)?.color != b.group(h)?.color)
    }

    @Test func newTabsAndGroups() {
        let (b, t) = browser(3)
        let g = b.makeGroup(with: t[0]); b.move(t[1], toGroup: g)
        b.select(t[0])
        let link = b.newTab(url: URL(string: "about:blank")!, select: false)
        #expect(link.groupID == g && b.tabs[1] === link)
        let empty = b.newTab()
        #expect(empty.groupID == nil && b.tabs[3] === empty)
        b.newTab(in: g)
        #expect(b.active.groupID == g && b.tabs[3] === b.active)
    }

    @Test func collapsing() {
        let (b, t) = browser(3)
        let g = b.makeGroup(with: t[1])
        b.select(t[1]); b.setCollapsed(g, true)
        #expect(b.active === t[2])                            // seçili sekme gizli kalmaz
        b.selectNeighbor(-1); #expect(b.active === t[0])      // ⌃Tab gizli olanları atlar
        b.close(t[0]); #expect(b.active === t[2] && b.group(g)?.isCollapsed == true)
        b.select(t[1]); #expect(b.group(g)?.isCollapsed == false)
        b.setCollapsed(g, true); b.close(t[2])                // yalnızca gizli sekme kaldıysa grup açılır
        #expect(b.active === t[1] && b.group(g)?.isCollapsed == false)
        b.setCollapsed(g, true)                               // gidecek yer yoksa yeni sekme
        #expect(b.tabs.count == 2 && b.active.groupID == nil)
    }

    @Test func closingGroup() {
        let (b, t) = browser(4)
        let g = b.makeGroup(with: t[1]); b.move(t[2], toGroup: g); b.select(t[1])
        b.closeGroup(g)
        #expect(b.tabs.map(\.id) == [t[0].id, t[3].id] && b.groups.isEmpty && b.active === t[3])
        let h = b.makeGroup(with: t[0]); b.move(t[3], toGroup: h); b.closeGroup(h)
        #expect(b.tabs.count == 1 && b.groups.isEmpty)
    }

    @Test func survivesRestart() throws {
        let site = try Site([:]); let file = JSONFile<Session>(url: site["oturum.json"])
        let (b, t) = browser(4, file: file)
        let g = b.makeGroup(with: t[0], name: "İş"); b.move(t[1], toGroup: g)
        b.edit(g) { $0.color = .green }; b.setCollapsed(g, true)
        b.makeGroup(with: t[3])                               // adsız grup
        b.saveSession()
        let r = Browser(sessionFile: file)
        #expect(r.session == b.session && r.groups == b.groups && r.tabs.map(\.groupID) == b.tabs.map(\.groupID))
        #expect(r.groups[0].isCollapsed && r.groups[1].name.isEmpty)
        // Grupsuz eski oturum dosyası da okunur
        try Data(#"{"tabs":[{"title":"Eski"}],"activeIndex":0}"#.utf8).write(to: file.url)
        #expect(Browser(sessionFile: file).tabs.map(\.title) == ["Eski"])
    }

    /// Sağ tık menüsündeki öğeler gerçekten çalışır.
    @Test func contextMenu() async throws {
        let (b, t) = browser(3)
        func run(_ title: String, _ tab: Tab, sub: Bool = false) {
            let menu = TabMenu.make(for: tab, in: b, ProfileManager(root: FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)")))
            let list = sub ? menu.items.compactMap(\.submenu).first!.items : menu.items
            let item = list.first { $0.title == title }!
            _ = item.target?.perform(item.action)
        }
        run("Yeni Gruba Ekle", t[0])
        let g = try #require(t[0].groupID)
        try await eventually("ad penceresi") { b.editingGroup == g }
        b.edit(g) { $0.name = "Okul" }
        run("Okul", t[2], sub: true); #expect(t[2].groupID == g)
        run("Gruptan Çıkar", t[2]); #expect(t[2].groupID == nil)
        run("Sekmeyi Kapat", t[0]); #expect(b.tabs.count == 2 && b.groups.isEmpty && b.editingGroup == nil)
    }

    @Test func dropPositions() {
        let g = UUID(), a = UUID(), c = UUID(), d = UUID()
        // [başlık 40][a 100][c 100] [d 100]
        var l = StripLayout(items: [.init(id: g, group: g, hidden: 0, width: 40), .init(id: a, group: g, width: 100),
                                    .init(id: c, group: g, width: 100), .init(id: d, group: nil, width: 100)])
        func drop(_ id: UUID, _ x: CGFloat) -> String { let r = l.dropTab(id, left: x); return "\(r.index)\(r.group == nil ? "" : "g")" }
        #expect(drop(d, 240) == "2" && drop(d, 230) == "2")   // küçük kıpırdama gruba sokmaz
        #expect(drop(d, 200) == "2g" && drop(d, 120) == "1g" && drop(d, 0) == "0")
        #expect(drop(c, 140) == "1g" && drop(c, 150) == "1g" && drop(c, 180) == "1" && drop(c, 240) == "2")
        #expect(l.dropGroup(g, left: 0) == 0 && l.dropGroup(g, left: 60) == 1)
        l.items[0].hidden = 2; l.items.removeSubrange(1...2)  // daraltılmış: arkasına düşer, içine girmez
        #expect(drop(d, 40) == "2" && drop(d, 10) == "0")
    }
}
