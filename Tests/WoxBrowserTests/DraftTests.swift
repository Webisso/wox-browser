import AppKit
import SwiftUI
import Testing
import WebKit
@testable import WoxBrowser

@Suite(.serialized, .timeLimit(.minutes(1))) struct DraftTests {
    private func fields(_ v: NSView?) -> [AddressField.Field] {
        guard let v else { return [] }
        return ((v as? AddressField.Field).map { [$0] } ?? []) + v.subviews.flatMap { fields($0) }
    }
    private func type(_ text: String, in f: NSTextField, of w: NSWindow) {
        w.makeFirstResponder(f)
        f.currentEditor()!.selectAll(nil)
        f.currentEditor()!.insertText(text)
    }

    /// Yeni sekmeye yazılan, başka sekmeye gidip dönünce iki kutuda da durur.
    @Test func typedTextSurvivesSwitchingTabs() async throws {
        let site = try Site(["a.html": "<title>A</title>"])
        let b = Browser(); b.active.load(site["a.html"])
        let w = host(b); defer { w.close() }
        let page = b.active, blank = b.newTab(), other = b.newTab(), address = site["a.html"].absoluteString
        let bar = try #require(addressBar(in: w.contentView))
        func search() -> AddressField.Field? { fields(w.contentView).first { $0 !== bar } }
        func go(_ t: WoxBrowser.Tab, _ text: String) async throws {
            b.select(t)
            try await eventually("\(t.displayTitle): \(text)", timeout: .seconds(4)) { bar.stringValue == text && bar.currentEditor() == nil }
        }
        try await Task.sleep(for: .milliseconds(200))              // yeni sekmenin kendi odaklaması bitsin
        try await go(blank, "")
        type("yarım kalan", in: bar, of: w)
        try await go(page, address)
        try await go(other, "")
        try await go(blank, "yarım kalan")

        // Sayfanın ortasındaki arama kutusu ayrı tutulur.
        try await eventually("arama kutusu") { search() != nil }
        type("kedi", in: search()!, of: w)
        try await go(page, address)
        try await go(blank, "yarım kalan")
        try await eventually("arama kutusu duruyor") { search()?.stringValue == "kedi" }
        try await go(other, "")
        try await eventually("öbür sekmede yok") { search()?.stringValue == "" }

        // Açık sayfada yazılan sekme değişince durur; sayfaya tıklayınca adres geri gelir.
        try await go(page, address)
        type("deneme", in: bar, of: w)
        try await go(blank, "yarım kalan")
        try await go(page, "deneme")
        w.makeFirstResponder(bar); w.makeFirstResponder(nil)
        b.select(blank)
        try await go(page, address)

        // Esc ve açmak yazılanı siler.
        try await go(blank, "yarım kalan")
        w.makeFirstResponder(bar)
        (bar.currentEditor() as! NSTextView).doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        try await go(page, address)
        try await go(blank, "")
        type(site["a.html"].path, in: bar, of: w)
        (bar.currentEditor() as! NSTextView).doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await eventually("yol dosyayı açar") { blank.title == "A" && bar.stringValue == address }
        #expect(blank.drafts.isEmpty)
    }

    /// Menü komutları menünün kurulduğu değil, o anda öndeki pencereye gider.
    @Test func commandsFollowTheFrontWindow() {
        let m = ProfileManager(root: FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)"))
        let all = (0..<3).map { _ in m.openTemporaryWindow(); return m.current! }
        let item = DeveloperMenuItems(browser: all[0], front: { m.front })
        #expect(item.front?() === all[2])
        m.show(all[1])
        #expect(m.front === all[1] && item.front?() === all[1])
        for b in all { m.show(b); m.closeCurrentWindow() }
    }

    /// Play Console'un pencere zemini: WebKit'in bilmediği `if(style())`.
    @Test func styleIf() async throws {
        let levels = "if(style(--l:0):var(--c0); style(--l:3):var(--c3); else:var(--c9))"
        let site = try Site(["a.html": """
            <title>A</title><style>:root{--c0:rgb(0, 0, 0);--c3:rgb(3, 3, 3);--c9:rgb(9, 9, 9)}
            .dialog{--l:3;--bg:\(levels);background-color:var(--bg)}
            .card{--bg:\(levels);background-color:var(--bg)} .l0{--l:0} .l5{--l:5}
            .inner{background-color:if(style(--bg:var(--c3)):var(--c9); else:var(--c0))}
            @media (min-width:1px){.m{color:if(media(max-width:1px):var(--c0); not style(--l:3) and style(--l):var(--c3); else:var(--c9))}}
            .t::before{content:"if(a) b"}
            </style><p class=t id=t></p><div class=dialog id=d><p class=inner id=i>x</p></div><div class="card l0" id=c></div><div class="card" id=e></div><div class="m l5" id=m></div>
            """])
        let b = Browser(); b.active.load(site["a.html"])
        let w = host(b); defer { w.close() }
        try await eventually("A") { b.active.title == "A" }
        let page = b.active.webView!
        func style(_ id: String, _ p: String = "backgroundColor") async -> String? {
            try? await page.evaluateJavaScript("getComputedStyle(document.getElementById('\(id)')).\(p)") as? String
        }
        for (id, p, n) in [("d", "backgroundColor", 3), ("c", "backgroundColor", 0), ("e", "backgroundColor", 9), ("i", "backgroundColor", 9), ("m", "color", 3)] {
            try await eventually("\(id)") { await style(id, p) == "rgb(\(n), \(n), \(n))" }
        }
        #expect(try await page.evaluateJavaScript("getComputedStyle(t, '::before').content") as? String == "\"if(a) b\"")      // düz yazıya dokunulmaz
        // Sonradan değişen sınıf, eklenen öğe ve eklenen stil.
        _ = try await page.evaluateJavaScript("c.className = 'card dialog'; document.body.insertAdjacentHTML('beforeend', '<div class=\"card l0\" id=n></div><div class=z id=z></div>'); const s = document.createElement('style'); s.textContent = '.z{--q:1;--w:if(style(--q:1):rgb(1, 1, 1);else:rgb(2, 2, 2));background-color:var(--w)}'; document.head.append(s); 0")
        for (id, n) in [("n", 0), ("z", 1)] { try await eventually("\(id)") { await style(id) == "rgb(\(n), \(n), \(n))" } }
        try await eventually("c") { await style("c") == "rgb(3, 3, 3)" }
    }
}
