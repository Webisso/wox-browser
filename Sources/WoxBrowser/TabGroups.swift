import AppKit
import SwiftUI

/// Yan yana duran sekmelerin adı ve rengi olan grubu.
struct TabGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = ""
    var color: FolderColor
    var isCollapsed = false

    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "Adsız grup (\(color.name))" : n
    }
}

/// Kurallar: bir grubun sekmeleri hep yan yanadır, boş grup kalmaz, seçili sekme daraltılmış grupta olmaz.
extension Browser {
    func group(_ id: TabGroup.ID?) -> TabGroup? { id.flatMap { id in groups.first { $0.id == id } } }
    func tabs(in id: TabGroup.ID) -> [Tab] { tabs.filter { $0.groupID == id } }
    var visibleTabs: [Tab] { tabs.filter { group($0.groupID)?.isCollapsed != true } }

    /// Yeni grup açar; kullanılmayan ilk rengi verir.
    @discardableResult
    func makeGroup(with tab: Tab, name: String = "") -> TabGroup.ID {
        let order: [FolderColor] = [.blue, .green, .orange, .purple, .teal, .pink, .yellow, .red]
        let color = order.first { c in !groups.contains { $0.color == c } } ?? .blue
        let g = TabGroup(name: name, color: color)
        // Eski grubun ortasından çıkıyorsa yeni grup onun arkasına gelir.
        let last = tab.groupID.flatMap { old in tabs.last { $0.groupID == old } }
        groups.append(g)
        tab.groupID = g.id
        if let last, last !== tab, let from = tabs.firstIndex(where: { $0 === tab }) {
            tabs.remove(at: from)
            tabs.insert(tab, at: tabs.firstIndex { $0 === last }! + 1)
        }
        tidyGroups()
        return g.id
    }

    /// Grubu açar ve adını yazmak için penceresini gösterir.
    func startGroup(with tab: Tab) {
        let id = makeGroup(with: tab)
        DispatchQueue.main.async { self.editingGroup = id }
    }

    /// Sekmeyi grubun sonuna ekler; `nil` gruptan çıkarıp hemen arkasına koyar.
    func move(_ tab: Tab, toGroup id: TabGroup.ID?) {
        guard tab.groupID != id else { return }
        let anchor = id ?? tab.groupID
        let rest = tabs.filter { $0 !== tab }
        let index = rest.lastIndex { $0.groupID == anchor }.map { $0 + 1 } ?? tabs.firstIndex { $0 === tab } ?? rest.count
        place(tab, at: index, in: id)
    }

    /// `index`, sekme listeden çıkarıldıktan sonraki sıradır.
    func place(_ tab: Tab, at index: Int, in id: TabGroup.ID?) {
        guard let from = tabs.firstIndex(where: { $0 === tab }) else { return }
        let to = min(max(index, 0), tabs.count - 1)
        guard from != to || tab.groupID != id else { return }
        var list = tabs
        list.insert(list.remove(at: from), at: to)
        tab.groupID = id
        tabs = list
        tidyGroups()
    }

    /// Grubu bütün sekmeleriyle taşır; `index` grubun sekmeleri çıkarıldıktan sonraki sıradır.
    func placeGroup(_ id: TabGroup.ID, at index: Int) {
        var rest = tabs.filter { $0.groupID != id }
        rest.insert(contentsOf: tabs(in: id), at: min(max(index, 0), rest.count))
        guard rest.map(\.id) != tabs.map(\.id) else { return }
        tabs = rest
        tidyGroups()
    }

    func edit(_ id: TabGroup.ID, _ change: (inout TabGroup) -> Void) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        change(&groups[i])
        sessionChanged()
    }

    func setCollapsed(_ id: TabGroup.ID, _ collapsed: Bool) {
        if collapsed, active.groupID == id { leaveGroup(id) }
        edit(id) { $0.isCollapsed = collapsed }
    }

    /// Seçimi grubun dışındaki en yakın görünür sekmeye taşır; yoksa yeni sekme açar.
    private func leaveGroup(_ id: TabGroup.ID) {
        let hidden = Set(tabs.map(\.id)).subtracting(visibleTabs.map(\.id))
        let end = tabs.lastIndex { $0.groupID == id } ?? 0
        let outside = { (t: Tab) in t.groupID != id && !hidden.contains(t.id) }
        if let next = tabs[end...].first(where: outside) ?? tabs[..<end].last(where: outside) { select(next) } else { newTab() }
    }

    /// Sekmeler kalır, yalnızca grup kalkar.
    func ungroup(_ id: TabGroup.ID) {
        for tab in tabs(in: id) { tab.groupID = nil }
        tidyGroups()
    }

    func closeGroup(_ id: TabGroup.ID) {
        remember(tabs(in: id))
        if active.groupID == id { leaveGroup(id) }
        for tab in tabs(in: id) { close(tab, remembers: false) }
    }

    func newTab(in id: TabGroup.ID) {
        let tab = newTab()
        move(tab, toGroup: id)
    }

    /// Grupların kurallarını yeniden sağlar.
    func tidyGroups() {
        let known = Set(groups.map(\.id))
        for tab in tabs where tab.groupID.map({ !known.contains($0) }) == true { tab.groupID = nil }
        var seen = Set<TabGroup.ID>()
        let ordered = tabs.flatMap { tab -> [Tab] in
            guard let g = tab.groupID else { return [tab] }
            return seen.insert(g).inserted ? tabs(in: g) : []
        }
        if ordered.map(\.id) != tabs.map(\.id) { tabs = ordered }
        if groups.contains(where: { !seen.contains($0.id) }) { groups.removeAll { !seen.contains($0.id) } }
        if let e = editingGroup, !seen.contains(e) { editingGroup = nil }
        if let i = groups.firstIndex(where: { $0.id == active.groupID && $0.isCollapsed }) { groups[i].isCollapsed = false }
        sessionChanged()
    }
}

/// Sekme şeridindeki parçaların yeri ve sürüklenen parçanın nereye düşeceği.
struct StripLayout {
    struct Item {
        let id: UUID
        let group: TabGroup.ID?
        /// Grup başlığıysa arkasında gizlenen sekme sayısı (açık grupta 0); sekmeyse nil.
        var hidden: Int?
        let width: CGFloat
        var isHeader: Bool { hidden != nil }
        var tabCount: Int { hidden ?? 1 }
    }

    var items: [Item]
    var total: CGFloat { items.reduce(0) { $0 + $1.width } }

    func left(of id: UUID) -> CGFloat { items.prefix { $0.id != id }.reduce(0) { $0 + $1.width } }

    /// Sol kenarı `left` olan sekmenin yeri (sekme listeden çıkarılmış sayılır) ve grubu.
    func dropTab(_ id: UUID, left: CGFloat) -> (index: Int, group: TabGroup.ID?) {
        guard let moving = items.first(where: { $0.id == id }) else { return (0, nil) }
        var best = (distance: CGFloat.infinity, index: 0, group: moving.group)
        gaps(items.filter { $0.id != id }) { x, index, prev, next in
            // Daraltılmış grubun içine bırakılmaz.
            let inside = prev?.group != nil && (prev?.hidden ?? 0) == 0 ? prev?.group : nil
            let outside = inside == nil || next?.group != inside
            func consider(_ target: CGFloat, _ group: TabGroup.ID?) {
                if abs(target - left) < best.distance { best = (abs(target - left), index, group) }
            }
            // Grubun sonunda içerisi ile dışarısı aynı yerdir: çıkmak veya girmek için biraz daha çekmek gerekir.
            let half = moving.width / 2
            if let inside { consider(outside && moving.group != inside ? x - half : x, inside) }
            if outside { consider(inside != nil && moving.group == inside ? x + half : x, nil) }
        }
        return (best.index, best.group)
    }

    /// Grubun bütün olarak nereye düşeceği; başka grubun içine girmez.
    func dropGroup(_ id: TabGroup.ID, left: CGFloat) -> Int {
        var best = (distance: CGFloat.infinity, index: 0)
        gaps(items.filter { $0.group != id }) { x, index, prev, next in
            if let g = next?.group, g == prev?.group { return }
            if abs(x - left) < best.distance { best = (abs(x - left), index) }
        }
        return best.index
    }

    private func gaps(_ rest: [Item], _ visit: (CGFloat, Int, Item?, Item?) -> Void) {
        var x: CGFloat = 0, index = 0
        for i in 0...rest.count {
            visit(x, index, i > 0 ? rest[i - 1] : nil, i < rest.count ? rest[i] : nil)
            if i < rest.count { x += rest[i].width; index += rest[i].tabCount }
        }
    }
}

/// Şeritteki renkli grup başlığı. Tıklayınca daralır/açılır, sağ tıklayınca düzenlenir.
struct GroupChip: View {
    let group: TabGroup
    let count: Int
    let width: CGFloat
    let browser: Browser
    let onDrag: (CGFloat) -> Void
    let onRelease: () -> Void

    private static let font = NSFont.systemFont(ofSize: 12, weight: .semibold)

    static func label(_ g: TabGroup, count: Int) -> String {
        let name = g.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return g.isCollapsed ? (name.isEmpty ? "\(count)" : "\(name)  \(count)") : name
    }

    static func width(_ g: TabGroup, count: Int) -> CGFloat {
        let text = label(g, count: count)
        return text.isEmpty ? 24 : min(170, ceil((text as NSString).size(withAttributes: [.font: font]).width) + 26)
    }

    var body: some View {
        let text = Self.label(group, count: count)
        ZStack {
            if text.isEmpty {
                Circle().fill(group.color.color).frame(width: 14, height: 14)
            } else {
                Text(text).font(Font(Self.font)).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(group.color.color.needsLightText ? .white : .black)
                    .padding(.horizontal, 9).frame(width: width - 6, height: 22)
                    .background(group.color.color, in: .rect(cornerRadius: 7))
            }
            TabMouseArea(onPress: {}, onDrag: onDrag, onRelease: onRelease, onMiddleClick: {},
                         onClick: toggle, onRightClick: { browser.editingGroup = group.id; return nil })
        }
        .frame(width: width, height: 28)
        .help("\(group.displayName) · \(count) sekme\nTıkla: \(group.isCollapsed ? "aç" : "daralt") · Sağ tıkla: düzenle")
        .popover(isPresented: Binding { browser.editingGroup == group.id } set: { if !$0, browser.editingGroup == group.id { browser.editingGroup = nil } },
                 arrowEdge: .bottom) { GroupEditor(id: group.id, browser: browser) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.displayName) grubu, \(count) sekme")
        .accessibilityValue(group.isCollapsed ? "Daraltılmış" : "Açık")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .accessibilityAction(named: "Düzenle") { browser.editingGroup = group.id }
    }

    private func toggle() {
        withAnimation(.snappy(duration: 0.2)) { browser.setCollapsed(group.id, !group.isCollapsed) }
    }
}

/// Grubun adı, rengi ve işlemleri. Yazılan ad anında kaydedilir.
struct GroupEditor: View {
    let id: TabGroup.ID
    let browser: Browser
    @FocusState private var nameFocused: Bool

    var body: some View {
        if let group = browser.group(id) {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Grup adı (boş bırakılabilir)", text: Binding { browser.group(id)?.name ?? "" } set: { n in browser.edit(id) { $0.name = n } })
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .focused($nameFocused)
                    .onSubmit { browser.editingGroup = nil }
                HStack(spacing: 8) {
                    ForEach(FolderColor.allCases) { c in
                        Button { browser.edit(id) { $0.color = c } } label: {
                            Circle().fill(c.color).frame(width: 20, height: 20)
                                .padding(3)
                                .overlay { if group.color == c { Circle().strokeBorder(.primary, lineWidth: 2) } }
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain).help(c.name).accessibilityLabel(c.name)
                        .accessibilityAddTraits(group.color == c ? .isSelected : [])
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    action("Gruba Yeni Sekme Ekle", "plus") { browser.newTab(in: id) }
                    action("Grubu Dağıt (sekmeler kalır)", "rectangle.dashed") { browser.ungroup(id) }
                    action("Grubu ve \(browser.tabs(in: id).count) Sekmeyi Kapat", "xmark") {
                        if ProfileManager.confirmDisconnecting(browser.tabs(in: id).count { $0.terminal?.state == .connected }), ProfileManager.confirmDiscarding(browser.tabs(in: id).count { $0.database?.hasUnsaved == true }) { browser.closeGroup(id) }
                    }
                }
            }
            .padding(16)
            .frame(width: 300)
            .onAppear { nameFocused = true }
        }
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button { browser.editingGroup = nil; run() } label: {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Seçili sekmenin grup işlemleri (menü çubuğu ve ayarlar düğmesi).
struct TabGroupMenuItems: View {
    let browser: Browser?
    /// Menü çubuğundaki kopyada verilir: komut, basıldığı anda öndeki pencereye gider. Kısayollar da yalnızca orada tanımlanır.
    var front: (() -> Browser?)?
    private var hasShortcuts: Bool { front != nil }
    private var target: Browser? { front.map { $0() } ?? browser }

    var body: some View {
        let tab = browser?.active
        Button("Sekmeyi Yeni Gruba Ekle", systemImage: "plus.rectangle.on.folder") { if let browser = target { browser.startGroup(with: browser.active) } }
            .keyboardShortcut(hasShortcuts ? KeyboardShortcut("g", modifiers: [.command, .option]) : nil)
            .disabled(tab == nil)
        IconMenu("Sekmeyi Gruba Ekle", systemImage: "folder") {
            ForEach((browser?.groups ?? []).filter { $0.id != tab?.groupID }) { g in
                Button { if let browser = target { browser.move(browser.active, toGroup: g.id) } } label: {
                    Label { Text(g.displayName) } icon: { FolderColor.menuImage("circle.fill", g.color) }
                }
            }
        }
        .disabled(browser?.groups.contains { $0.id != tab?.groupID } != true)
        Button("Sekmeyi Gruptan Çıkar", systemImage: "folder.badge.minus") { if let browser = target { browser.move(browser.active, toGroup: nil) } }
            .disabled(tab?.groupID == nil)
    }
}

/// Sekmeye sağ tıklayınca açılan menü.
enum TabMenu {
    static func make(for tab: Tab, in browser: Browser, _ manager: ProfileManager) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(Self.item("Yeni Gruba Ekle", "plus.rectangle.on.folder") { browser.startGroup(with: tab) })
        let others = browser.groups.filter { $0.id != tab.groupID }
        if !others.isEmpty {
            let parent = NSMenuItem(title: "Gruba Ekle", action: nil, keyEquivalent: "")
            parent.show("folder")
            let sub = NSMenu()
            for g in others {
                let item = Self.item(g.displayName, "circle.fill") { browser.move(tab, toGroup: g.id) }
                item.image = item.image?.withSymbolConfiguration(.init(paletteColors: [g.color.nsColor]))
                sub.addItem(item)
            }
            parent.submenu = sub
            menu.addItem(parent)
        }
        if tab.groupID != nil { menu.addItem(Self.item("Gruptan Çıkar", "folder.badge.minus") { browser.move(tab, toGroup: nil) }) }
        menu.addItem(.separator())
        let window = Self.item("Yeni Pencereye Taşı", "macwindow.badge.plus") { manager.detach(tab, from: browser) }
        window.isEnabled = browser.tabs.count > 1
        menu.addItem(window)
        let reload = Self.item("Yenile", "arrow.clockwise") { tab.reload() }
        reload.isEnabled = tab.url != nil && tab.internalPage == nil
        menu.addItem(reload)
        menu.addItem(Self.item("Sekmeyi Kapat", "xmark") { browser.closeAsking(tab) })
        if let last = browser.closed.last {
            menu.addItem(Self.item(last.window == nil ? "Kapanan Sekmeyi Yeniden Aç" : "Kapanan Pencereyi Yeniden Aç", "arrow.uturn.backward") { manager.reopenClosed() })
        }
        return menu
    }

    private static func item(_ title: String, _ symbol: String, run: @escaping () -> Void) -> NSMenuItem {
        let action = Action(run)
        let item = NSMenuItem(title: title, action: #selector(Action.fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action      // `target` nesneyi yaşatmaz
        item.show(symbol)
        return item
    }

    private final class Action: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { run() }
    }
}
