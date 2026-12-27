import AppKit
import SwiftUI

extension Color {
    /// "#RRGGBB"
    init?(hex: String) {
        guard hex.hasPrefix("#"), hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(.sRGB, red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    /// Bu zeminde açık renk yazı mı okunur? (WCAG göreli parlaklık)
    var needsLightText: Bool {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
        return l < 0.18
    }
}

/// Klasörlere verilebilen renkler; sistem renkleri açık ve koyu temaya kendiliğinden uyar.
enum FolderColor: String, Codable, CaseIterable, Identifiable {
    case red, orange, yellow, green, teal, blue, purple, pink
    var id: Self { self }

    var name: String {
        switch self {
        case .red: "Kırmızı"
        case .orange: "Turuncu"
        case .yellow: "Sarı"
        case .green: "Yeşil"
        case .teal: "Turkuaz"
        case .blue: "Mavi"
        case .purple: "Mor"
        case .pink: "Pembe"
        }
    }

    var nsColor: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .teal: .systemTeal
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    /// Menüler simgeleri tek renge çevirdiği için renkli resim olarak veriyoruz.
    static func menuImage(_ symbol: String, _ color: FolderColor?) -> Image {
        let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
        guard let color, let tinted = base.withSymbolConfiguration(.init(paletteColors: [color.nsColor])) else {
            return Image(nsImage: base)
        }
        tinted.isTemplate = false
        return Image(nsImage: tinted)
    }
}

/// Klasör için renk seçme menüsü.
struct FolderColorMenu: View {
    let folder: Bookmark
    let store: BookmarkStore

    var body: some View {
        IconMenu("Renk") {
            ForEach(FolderColor.allCases) { c in
                Button { store.setColor(folder.id, c) } label: {
                    Label { Text(folder.color == c ? "\(c.name) ✓" : c.name) } icon: { FolderColor.menuImage("circle.fill", c) }
                }
            }
            Divider()
            Button("Renksiz") { store.setColor(folder.id, nil) }.disabled(folder.color == nil)
        }
    }
}
