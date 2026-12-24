import AppKit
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

    let bookmarks: BookmarkStore
    @ObservationIgnored private let sessionFile: JSONFile<Session>?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    /// `sessionFile` verilmezse hiçbir şey diske yazılmaz (testler için).
    init(sessionFile: JSONFile<Session>? = nil, bookmarks: BookmarkStore = BookmarkStore()) {
        self.bookmarks = bookmarks
        self.sessionFile = sessionFile
        let saved = sessionFile?.load()
        var restored = saved?.tabs.map { Tab(url: $0.url, title: $0.title) } ?? []
        if restored.isEmpty { restored = [Tab()] }
        let index = min(max(saved?.activeIndex ?? 0, 0), restored.count - 1)
        activeID = restored[index].id
        tabs = restored
        for tab in tabs { tab.browser = self }
        bookmarks.onError = { [weak self] in self?.message = $0 }
        // Yalnızca seçili sekme yüklenir; diğerleri tıklanana kadar uykuda kalır.
        active.wake()
        if active.url == nil { addressFocusRequest = 1 }
    }

    // MARK: Oturum

    var session: Session {
        Session(tabs: tabs.map { .init(url: $0.url, title: $0.title) },
                activeIndex: tabs.firstIndex { $0.id == activeID } ?? 0)
    }

    /// Art arda gelen değişiklikleri birleştirip bir saniye sonra yazar.
    func sessionChanged() {
        guard sessionFile != nil, pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.saveSession()
        }
    }

    func saveSession() {
        pendingSave?.cancel()
        pendingSave = nil
        do { try sessionFile?.save(session) } catch { NSLog("Oturum kaydedilemedi: \(error)") }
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
        sessionChanged()
    }

    func select(_ tab: Tab) {
        activeID = tab.id
        tab.wake()
        sessionChanged()
    }

    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if tabs.count == 1 { newTab() }
        tabs.remove(at: index)
        if activeID == tab.id { select(tabs[min(index, tabs.count - 1)]) }
        tab.discardWebView()
        sessionChanged()
    }

    func move(_ tab: Tab, to target: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let to = min(max(target, 0), tabs.count - 1)
        guard from != to else { return }
        tabs.insert(tabs.remove(at: from), at: to)
        sessionChanged()
    }

    /// Sonraki (+1) veya önceki (-1) sekme; uçlarda başa döner.
    func selectNeighbor(_ step: Int) {
        guard let i = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        select(tabs[(i + step + tabs.count) % tabs.count])
    }

    // MARK: Yer işaretleri

    /// Normal tıklama aynı sekmede, ⌘ ile tıklama arka planda yeni sekmede açar.
    func open(bookmark url: URL) {
        if NSEvent.modifierFlags.contains(.command) {
            newTab(url: url, select: false)
        } else {
            active.load(url)
        }
    }

    func bookmarkActivePage(in folder: Bookmark.ID? = nil) {
        guard let url = active.url, !bookmarks.contains(url) else { return }
        bookmarks.add(.link(active.displayTitle, url), to: folder)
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
