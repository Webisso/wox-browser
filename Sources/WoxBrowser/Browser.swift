import Foundation
import Observation
import WebKit

/// Pencerenin durumu: sekmeler ve hangisinin seçili olduğu.
@Observable
final class Browser {
    private(set) var tabs: [Tab] = []
    private(set) var activeID: Tab.ID
    /// Kullanıcıya gösterilecek kısa bilgi.
    var message: String?
    /// Her artışta adres çubuğu odaklanır.
    private(set) var addressFocusRequest = 0

    init() {
        let first = Tab()
        activeID = first.id
        first.browser = self
        tabs = [first]
        addressFocusRequest = 1
    }

    var active: Tab { tabs.first { $0.id == activeID } ?? tabs[0] }

    // MARK: Sekmeler

    @discardableResult
    func newTab(url: URL? = nil, select selected: Bool = true) -> Tab {
        let tab = Tab()
        insert(tab, select: selected)
        if let url { tab.load(url) } else if selected { focusAddress() }
        return tab
    }

    /// Bir sayfanın açtığı yeni pencereyi sekme olarak alır.
    func adopt(_ webView: WKWebView, url: URL?) {
        let tab = Tab(url: url)
        tab.attach(webView)
        insert(tab, select: true)
    }

    private func insert(_ tab: Tab, select selected: Bool) {
        tab.browser = self
        let index = tabs.firstIndex { $0.id == activeID } ?? tabs.count - 1
        tabs.insert(tab, at: index + 1)
        if selected { select(tab) }
    }

    func select(_ tab: Tab) {
        activeID = tab.id
    }

    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if tabs.count == 1 { newTab() }
        tabs.remove(at: index)
        if activeID == tab.id { select(tabs[min(index, tabs.count - 1)]) }
        tab.discardWebView()
    }

    func move(_ tab: Tab, to target: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let to = min(max(target, 0), tabs.count - 1)
        guard from != to else { return }
        tabs.insert(tabs.remove(at: from), at: to)
    }

    /// Sonraki (+1) veya önceki (-1) sekme; uçlarda başa döner.
    func selectNeighbor(_ step: Int) {
        guard let i = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        select(tabs[(i + step + tabs.count) % tabs.count])
    }

    // MARK: Adres çubuğu

    func focusAddress() { addressFocusRequest += 1 }

    func open(address text: String) {
        guard let url = AddressParser.url(for: text) else { return }
        active.load(url)
    }

    func focusPage() {
        guard let webView = active.webView else { return }
        webView.window?.makeFirstResponder(webView)
    }
}
