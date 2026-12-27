import AppKit
import SwiftUI

/// Dişli düğmesi. Yakınlaştırma satırı menüyü kapatmadan çalışsın diye menü AppKit ile açılır.
struct MainMenuButton: View {
    let browser: Browser
    let manager: ProfileManager
    @State private var anchor = Anchor()

    var body: some View {
        IconButton("gearshape", "Ayarlar ve diğer seçenekler") {
            guard let v = anchor.view else { return }
            Self.menu(browser, manager).popUp(positioning: nil, at: NSPoint(x: 0, y: v.isFlipped ? v.bounds.maxY + 5 : -5), in: v)
        }
        .background(AnchorView(anchor: anchor))
    }

    static let zoomTitle = "Yakınlaştırma"

    static func menu(_ browser: Browser, _ manager: ProfileManager) -> NSMenu {
        let menu = NSHostingMenu(rootView: MainMenuItems(browser: browser, manager: manager).labelStyle(.titleAndIcon))
        menu.update()
        if let item = menu.items.first(where: { $0.title == zoomTitle }) {
            let row = NSHostingView(rootView: ZoomRow(browser: browser))
            row.frame.size = row.fittingSize
            row.appearance = NSApp.effectiveAppearance      // menü uygulamanın temasında açılır
            row.autoresizingMask = .width
            item.view = row
        }
        return menu
    }

    private final class Anchor { weak var view: NSView? }

    private struct AnchorView: NSViewRepresentable {
        let anchor: Anchor
        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ v: NSView, context: Context) { anchor.view = v }
    }
}

/// Yakınlaştırma  − %100 +
struct ZoomRow: View {
    let browser: Browser

    var body: some View {
        let isOn = browser.active.url?.host() != nil && (browser.active.webView != nil || browser.active.terminal != nil)
        HStack(spacing: 0) {
            Image(systemName: "plus.magnifyingglass").font(.system(size: 12)).frame(width: 18).padding(.trailing, 8)
            Text(MainMenuButton.zoomTitle).font(.system(size: 13)).fixedSize()
            Spacer(minLength: 14)
            step("minus", "Uzaklaştır", -1)
            Button { browser.zoom(0) } label: {
                Text("%\(Int((browser.zoom(for: browser.active.url) * 100).rounded()))").font(.system(size: 12)).monospacedDigit().frame(width: 44, height: 22).contentShape(.rect)
            }
            .buttonStyle(.plain).help("Gerçek boyuta dön").accessibilityLabel("Gerçek boyut")
            step("plus", "Yakınlaştır", 1)
        }
        .padding(.leading, 15).padding(.trailing, 12).frame(height: 28)
        .foregroundStyle(Color(nsColor: .labelColor))
        .opacity(isOn ? 1 : 0.4).disabled(!isOn)
    }

    private func step(_ symbol: String, _ label: String, _ way: Int) -> some View {
        Button { browser.zoom(way) } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 22)
                .background(Color(nsColor: .labelColor).opacity(0.14), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}
