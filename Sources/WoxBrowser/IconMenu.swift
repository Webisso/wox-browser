import AppKit
import SwiftUI

// macOS 27 menülerdeki simgeleri uygulama açıkça istemedikçe gizliyor.
// `.titleAndIcon` alt menülere geçmediği için her menü kendi içeriğine uygular.

/// Maddelerinin simgeleri görünen menü.
struct IconMenu<Content: View, Title: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let label: Title

    var body: some View { Menu { content.labelStyle(.titleAndIcon) } label: { label } }
}

extension IconMenu where Title == Label<Text, Image> {
    init(_ title: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }
}

extension IconMenu where Title == Text {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }
}

/// Menü çubuğundaki karşılıkları.
struct IconCommandMenu<Content: View>: Commands {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some Commands { CommandMenu(title) { content.labelStyle(.titleAndIcon) } }
}

struct IconCommandGroup<Content: View>: Commands {
    let place: CommandGroupPlacement
    @ViewBuilder let content: Content

    init(replacing place: CommandGroupPlacement, @ViewBuilder content: () -> Content) {
        self.place = place
        self.content = content()
    }

    var body: some Commands { CommandGroup(replacing: place) { content.labelStyle(.titleAndIcon) } }
}

extension NSMenuItem {
    /// Simgeyi koyar ve göründüğünden emin olur.
    func show(_ symbol: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { preferredImageVisibility = .visible }
    }
}
