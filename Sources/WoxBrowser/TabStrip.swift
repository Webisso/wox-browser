import SwiftUI

/// Pencerenin en üstündeki sekme şeridi. Sekmeler sürüklenerek sıralanır.
struct TabStrip: View {
    static let height: CGFloat = 38
    static let trafficLights: CGFloat = 78

    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager
    @State private var drag: Drag?

    /// `id` bir sekme ya da bütünüyle taşınan bir gruptur.
    private struct Drag {
        let id: UUID
        let startLeft: CGFloat
        var translation: CGFloat
    }

    private enum Piece: Identifiable {
        case header(TabGroup, count: Int), tab(Tab)
        var id: UUID {
            switch self {
            case .header(let g, _): g.id
            case .tab(let t): t.id
            }
        }
    }

    /// Soldan sağa grup başlıkları ve görünen sekmeler.
    private var pieces: [Piece] {
        var last: TabGroup.ID?
        return browser.tabs.flatMap { tab -> [Piece] in
            defer { last = tab.groupID }
            guard let g = browser.group(tab.groupID) else { return [.tab(tab)] }
            let header: [Piece] = last == g.id ? [] : [.header(g, count: browser.tabs(in: g.id).count)]
            return header + (g.isCollapsed ? [] : [.tab(tab)])
        }
    }

    private func layout(_ pieces: [Piece], available: CGFloat) -> StripLayout {
        var headers: CGFloat = 0, count = 0
        for p in pieces {
            switch p {
            case .header(let g, let n): headers += GroupChip.width(g, count: n)
            case .tab: count += 1
            }
        }
        let width = min(220, max(44, (available - headers) / CGFloat(max(count, 1))))
        return StripLayout(items: pieces.map { p in
            switch p {
            case .header(let g, let n): .init(id: g.id, group: g.id, hidden: g.isCollapsed ? n : 0, width: GroupChip.width(g, count: n))
            case .tab(let t): .init(id: t.id, group: t.groupID, width: width)
            }
        })
    }

    var body: some View {
        GeometryReader { g in
            let available = g.size.width - Self.trafficLights - 28 - 40
            let pieces = pieces
            let layout = layout(pieces, available: available)
            HStack(spacing: 0) {
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(Array(zip(pieces, layout.items)), id: \.0.id) { piece, item in
                                view(piece, item, layout).id(piece.id)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .frame(width: min(max(available, 0), layout.total))
                    .onChange(of: browser.activeID) { _, id in
                        if drag == nil { scroller.scrollTo(id) }
                    }
                }
                IconButton("plus", "Yeni Sekme") { browser.newTab() }.padding(.leading, 2)
                Color.clear.contentShape(.rect).gesture(WindowDragGesture())
            }
            .padding(.leading, Self.trafficLights)
            .frame(height: Self.height)
        }
        .frame(height: Self.height)
        .modifier(FileDrop(browser: browser, takesText: true))
    }

    private func view(_ piece: Piece, _ item: StripLayout.Item, _ layout: StripLayout) -> some View {
        let dragging = drag != nil && (drag?.id == item.id || drag?.id == item.group)
        return Group {
            switch piece {
            case .header(let g, let count):
                GroupChip(group: g, count: count, width: item.width, browser: browser,
                          onDrag: { dragged(g.id, by: $0, layout) }, onRelease: released)
            case .tab(let tab):
                TabItem(
                    tab: tab, isActive: tab.id == browser.activeID, width: item.width,
                    onPress: { browser.select(tab) },
                    onDrag: { dx in
                        // Tek sekmeli grubun sekmesi grubuyla birlikte taşınır.
                        if let g = tab.groupID, drag?.id != tab.id, browser.tabs(in: g).count == 1 { dragged(g, by: dx, layout) } else { dragged(tab.id, by: dx, layout) }
                    },
                    onRelease: released,
                    onTearOff: { grab in
                        drag = nil
                        return manager.tearOff(tab, from: browser, grab: grab)
                    },
                    onClose: { browser.closeAsking(tab) },
                    menu: { TabMenu.make(for: tab, in: browser, manager) }
                )
            }
        }
        .frame(height: Self.height)
        .overlay(alignment: .bottom) {
            if let g = browser.group(item.group) {
                Rectangle().fill(g.color.color).frame(height: 2).padding(.bottom, 1).padding(.leading, item.isHeader ? 4 : 0).allowsHitTesting(false)
            }
        }
        // Sıra değiştikçe sürüklenenin fareyi takip etmesi için kalan kayma.
        .offset(x: dragging ? drag.map { $0.startLeft + $0.translation - layout.left(of: $0.id) } ?? 0 : 0)
        .zIndex(dragging ? 1 : 0)
        .transaction { if dragging { $0.animation = nil } }
    }

    private func dragged(_ id: UUID, by translation: CGFloat, _ layout: StripLayout) {
        var d = drag.flatMap { $0.id == id ? $0 : nil } ?? Drag(id: id, startLeft: layout.left(of: id), translation: 0)
        d.translation = translation
        let left = d.startLeft + translation
        withAnimation(.snappy(duration: 0.18)) {
            if let tab = browser.tabs.first(where: { $0.id == id }) {
                let drop = layout.dropTab(id, left: left)
                browser.place(tab, at: drop.index, in: drop.group)
            } else {
                browser.placeGroup(id, at: layout.dropGroup(id, left: left))
            }
        }
        drag = d
    }

    private func released() { withAnimation(.snappy(duration: 0.18)) { drag = nil } }
}

private struct TabItem: View {
    let tab: Tab
    let isActive: Bool
    let width: CGFloat
    let onPress: () -> Void
    let onDrag: (CGFloat) -> Void
    let onRelease: () -> Void
    let onTearOff: (CGFloat) -> Bool
    let onClose: () -> Void
    let menu: () -> NSMenu
    @State private var hovering = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(.quaternary.opacity(isActive ? 1 : hovering ? 0.5 : 0))
            HStack(spacing: 6) {
                if tab.isSleeping {
                    Image(systemName: "zzz")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 16)
                        .accessibilityLabel("Uykuda")
                } else if tab.isLoading {
                    ProgressView().controlSize(.mini).frame(width: 16)
                } else if tab.url != nil {
                    SiteIcon(url: tab.url, title: tab.displayTitle, size: 15)
                }
                Text(tab.displayTitle).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                    .opacity(tab.isSleeping ? 0.6 : 1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .padding(.trailing, showsClose ? 24 : 8)

            TabMouseArea(onPress: onPress, onDrag: onDrag, onRelease: onRelease, onMiddleClick: onClose, onRightClick: menu, onTearOff: onTearOff)

            if showsClose {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                        .frame(width: 18, height: 18).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Sekmeyi Kapat")
                .accessibilityLabel("\(tab.displayTitle) sekmesini kapat")
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 5)
            }
        }
        .frame(width: width - 4, height: 28)
        .padding(.horizontal, 2)
        .onHover { hovering = $0 }
        .help(tab.displayTitle)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.displayTitle)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onPress() }
    }

    private var showsClose: Bool { width >= 80 ? (isActive || hovering) : isActive && width >= 44 }
}

/// Fareyi AppKit ile dinliyoruz: şerit başlık çubuğunun yerinde durduğu için
/// SwiftUI'nin sürükleme hareketi sekme yerine pencereyi taşıyabiliyor.
struct TabMouseArea: NSViewRepresentable {
    var onPress: () -> Void
    var onDrag: (CGFloat) -> Void
    var onRelease: () -> Void
    var onMiddleClick: () -> Void
    /// Sürüklemeden bırakılınca.
    var onClick: () -> Void = {}
    /// Dönen menü imlecin yanında açılır.
    var onRightClick: () -> NSMenu? = { nil }
    /// Şeritten dışarı çekilince; `true` dönerse sürüklemeyi devralmıştır. Verilen sayı farenin sekmenin solundan uzaklığıdır.
    var onTearOff: ((CGFloat) -> Bool)?

    /// Fare şeritten bu kadar uzaklaşınca sekme ayrılır; elin hafif kayması yetmesin.
    static let tearDistance: CGFloat = 30

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ v: Area, context: Context) { v.actions = self }

    final class Area: NSView {
        var actions: TabMouseArea?
        private var startX: CGFloat? { didSet { updateMovability() } }
        private var isHovered = false { didSet { updateMovability() } }
        private var dragging = false
        private var grab: CGFloat = 0

        /// Şerit başlık çubuğunun yerinde olduğu için macOS, sekme sürüklenirken pencereyi de taşımaya
        /// başlayabiliyor; `mouseDownCanMoveWindow` buna yetmiyor. Fare sekmenin üstündeyken ya da
        /// sürükleme sürerken pencereyi sabitliyoruz.
        /// Pencereyi sabit tutan sekme alanları ve pencereleri.
        private static var holders: [ObjectIdentifier: ObjectIdentifier] = [:]

        private func updateMovability(in old: NSWindow? = nil) {
            guard let window = old ?? window else { return }
            if old == nil, isHovered || startX != nil {
                Self.holders[ObjectIdentifier(self)] = ObjectIdentifier(window)
                window.isMovable = false
            } else if Self.holders.removeValue(forKey: ObjectIdentifier(self)) != nil,
                      !Self.holders.values.contains(ObjectIdentifier(window)) {
                window.isMovable = true
            }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        required init?(coder: NSCoder) { fatalError() }

        override func mouseEntered(with event: NSEvent) { isHovered = true }
        override func mouseExited(with event: NSEvent) { isHovered = false }

        override func viewWillMove(toWindow new: NSWindow?) {
            // Sekme kapandı ya da gizlendi: pencere sabit kalmasın.
            if let window, new !== window { updateMovability(in: window) }
            super.viewWillMove(toWindow: new)
        }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func rightMouseDown(with event: NSEvent) {
            if let menu = actions?.onRightClick() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
        }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
            startX = event.locationInWindow.x
            grab = convert(event.locationInWindow, from: nil).x
            dragging = false
            actions?.onPress()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let startX else { return }
            let dx = event.locationInWindow.x - startX
            if !dragging, abs(dx) < 5, !isOutside(event) { return }
            dragging = true
            if isOutside(event), let tearOff = actions?.onTearOff {
                let grab = grab
                self.startX = nil
                dragging = false
                if tearOff(grab) { return }
                self.startX = startX
                dragging = true
            }
            actions?.onDrag(dx)
        }

        private func isOutside(_ event: NSEvent) -> Bool {
            guard let window else { return false }
            let p = event.locationInWindow, d = TabMouseArea.tearDistance, own = convert(bounds, to: nil)
            return p.y < own.minY - d || p.y > own.maxY + d || p.x < -d || p.x > window.frame.width + d
        }

        override func mouseUp(with event: NSEvent) {
            if dragging { actions?.onRelease() } else if startX != nil { actions?.onClick() }
            startX = nil
            dragging = false
        }

        override func otherMouseUp(with event: NSEvent) {
            if event.buttonNumber == 2 { actions?.onMiddleClick() }
        }
    }
}
