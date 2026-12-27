import AppKit
import Observation

/// Bir profilin son kapanan sekmeleri; ⇧⌘T en sondan başlayarak geri açar. Diske yazılmaz.
@Observable
final class ClosedTabs {
    struct Item {
        let url: URL
        let title: String
        /// WebKit'in geri/ileri geçmişi ve kaydırma yeri.
        let state: Any?
        let index: Int
        let group: TabGroup?
    }

    /// Birlikte kapananlar: tek sekme, bir grup ya da bir pencere.
    struct Entry {
        let items: [Item]
        /// Kapanan pencerenin yeri; sekme ve gruplarda nil.
        var window: NSRect?
        var selected = 0
        let date = Date.now
    }

    private(set) var entries: [Entry] = []
    var isEmpty: Bool { entries.isEmpty }
    var last: Entry? { entries.last }

    func add(_ e: Entry) {
        guard !e.items.isEmpty else { return }
        entries.append(e)
        if entries.count > 25 { entries.removeFirst(entries.count - 25) }
    }

    func takeLast() -> Entry? { entries.popLast() }

    /// Geçmişle birlikte silinir.
    func forget(since date: Date) { entries.removeAll { $0.date >= date } }
}

extension Browser {
    /// Boş sekmeler ve geçici pencere hatırlanmaz.
    private func closedItem(_ tab: Tab) -> ClosedTabs.Item? {
        guard !isTemporary, let url = tab.url, url.scheme != "about", url != settings.values.newTabURL || tab.canGoBack else { return nil }
        return .init(url: url, title: tab.title, state: tab.savedState, index: tabs.firstIndex { $0.id == tab.id } ?? tabs.count, group: group(tab.groupID))
    }

    /// Kapanmak üzere olan sekmeleri hatırlar.
    func remember(_ list: [Tab], window: NSRect? = nil) {
        let kept = list.compactMap { t in closedItem(t).map { (t.id, $0) } }
        closed.add(.init(items: kept.map(\.1), window: window, selected: kept.firstIndex { $0.0 == activeID } ?? 0))
    }

    /// Sekmeleri eski yerlerine ve gruplarına koyar. Yalnızca seçilen yüklenir, ötekiler uykuda bekler.
    func restore(_ entry: ClosedTabs.Entry) {
        let blank = isOnlyFreshTab ? active : nil
        let new = entry.items.map { i in
            let tab = Tab(url: i.url, title: i.title, state: i.state)
            tab.browser = self
            return (tab, i)
        }
        put(new.map { ($0.0, $0.1.index, $0.1.group) })
        select(new[min(entry.selected, new.count - 1)].0)
        if let blank { close(blank) }
        DispatchQueue.main.async { self.focusPage() }
    }

    func clearHistory(since date: Date = .distantPast) {
        history.clear(since: date)
        closed.forget(since: date)
    }
}
