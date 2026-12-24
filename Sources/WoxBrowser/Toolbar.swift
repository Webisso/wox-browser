import SwiftUI

/// Geri, ileri, yenile ve adres çubuğu.
struct Toolbar: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        let tab = browser.active
        HStack(spacing: 4) {
            IconButton("chevron.left", "Geri", enabled: tab.canGoBack) { tab.goBack() }
            IconButton("chevron.right", "İleri", enabled: tab.canGoForward) { tab.goForward() }
            if tab.isLoading {
                IconButton("xmark", "Durdur") { tab.stop() }
            } else {
                IconButton("arrow.clockwise", "Yenile", enabled: tab.url != nil) { tab.reload() }
            }

            HStack(spacing: 4) {
                AddressField(
                    tabID: tab.id,
                    text: tab.url?.absoluteString ?? "",
                    focusRequest: browser.addressFocusRequest,
                    onSubmit: { browser.open(address: $0); DispatchQueue.main.async { browser.focusPage() } },
                    onCancel: { browser.focusPage() }
                )
                StarMenu()
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(height: 28)
            .background(.quaternary.opacity(0.6), in: .capsule)
            .padding(.leading, 4)
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .overlay(alignment: .bottomLeading) {
            if tab.isLoading {
                GeometryReader { g in
                    Rectangle().fill(.tint).frame(width: g.size.width * tab.progress)
                }
                .frame(height: 2)
            }
        }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    let enabled: Bool
    let action: () -> Void
    @State private var hovering = false

    init(_ symbol: String, _ label: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.enabled = enabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(.quaternary.opacity(hovering && enabled ? 1 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
