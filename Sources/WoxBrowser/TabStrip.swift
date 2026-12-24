import SwiftUI

/// Pencerenin en üstündeki sekme şeridi. Sekmeler sürüklenerek sıralanır.
struct TabStrip: View {
    static let height: CGFloat = 38
    private static let trafficLights: CGFloat = 78

    @Environment(Browser.self) private var browser
    @State private var drag: Drag?

    private struct Drag {
        let id: Tab.ID
        let startIndex: Int
        var translation: CGFloat
    }

    var body: some View {
        GeometryReader { g in
            let available = g.size.width - Self.trafficLights - 28 - 40
            let width = min(220, max(44, available / CGFloat(max(browser.tabs.count, 1))))
            HStack(spacing: 0) {
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(browser.tabs) { tab in
                                item(tab, width: width).id(tab.id)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .frame(width: min(max(available, 0), width * CGFloat(browser.tabs.count)))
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
    }

    private func item(_ tab: Tab, width: CGFloat) -> some View {
        let dragging = drag?.id == tab.id
        return TabItem(
            tab: tab, isActive: tab.id == browser.activeID, width: width,
            onPress: { browser.select(tab) },
            onDrag: { translation in
                guard let index = browser.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
                var d = drag ?? Drag(id: tab.id, startIndex: index, translation: 0)
                d.translation = translation
                let target = d.startIndex + Int((translation / width).rounded())
                withAnimation(.snappy(duration: 0.18)) { browser.move(tab, to: target) }
                drag = d
            },
            onRelease: { withAnimation(.snappy(duration: 0.18)) { drag = nil } },
            onClose: { browser.close(tab) }
        )
        .offset(x: dragging ? offset(tab, width: width) : 0)
        .zIndex(dragging ? 1 : 0)
        .transaction { if dragging { $0.animation = nil } }
    }

    /// Sıra değiştikçe sekmenin fareyi takip etmesi için kalan kayma.
    private func offset(_ tab: Tab, width: CGFloat) -> CGFloat {
        guard let drag, let index = browser.tabs.firstIndex(where: { $0.id == tab.id }) else { return 0 }
        return drag.translation - CGFloat(index - drag.startIndex) * width
    }
}

private struct TabItem: View {
    let tab: Tab
    let isActive: Bool
    let width: CGFloat
    let onPress: () -> Void
    let onDrag: (CGFloat) -> Void
    let onRelease: () -> Void
    let onClose: () -> Void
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

            TabMouseArea(onPress: onPress, onDrag: onDrag, onRelease: onRelease, onMiddleClick: onClose)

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

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ v: Area, context: Context) { v.actions = self }

    final class Area: NSView {
        var actions: TabMouseArea?
        private var startX: CGFloat?
        private var dragging = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            startX = event.locationInWindow.x
            dragging = false
            actions?.onPress()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let startX else { return }
            let dx = event.locationInWindow.x - startX
            if !dragging, abs(dx) < 5 { return }
            dragging = true
            actions?.onDrag(dx)
        }

        override func mouseUp(with event: NSEvent) {
            if dragging { actions?.onRelease() }
            startX = nil
            dragging = false
        }

        override func otherMouseUp(with event: NSEvent) {
            if event.buttonNumber == 2 { actions?.onMiddleClick() }
        }
    }
}
