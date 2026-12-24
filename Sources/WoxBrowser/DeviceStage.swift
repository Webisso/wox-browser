import SwiftUI
import WebKit

/// Sayfanın denenebileceği ekran boyutları (CSS pikseli).
enum Device: String, CaseIterable, Identifiable {
    case smallPhone, phone, tablet, laptop, desktop
    var id: Self { self }

    var name: String {
        switch self {
        case .smallPhone: "Küçük telefon"
        case .phone: "Telefon"
        case .tablet: "Tablet"
        case .laptop: "Dizüstü"
        case .desktop: "Masaüstü"
        }
    }

    var symbol: String {
        switch self {
        case .smallPhone, .phone: "iphone"
        case .tablet: "ipad"
        case .laptop: "laptopcomputer"
        case .desktop: "display"
        }
    }

    var size: CGSize {
        switch self {
        case .smallPhone: CGSize(width: 360, height: 640)
        case .phone: CGSize(width: 390, height: 844)
        case .tablet: CGSize(width: 820, height: 1180)
        case .laptop: CGSize(width: 1280, height: 800)
        case .desktop: CGSize(width: 1920, height: 1080)
        }
    }
}

/// Ana sayfanın yanında aynı adresi başka boyutta gösteren ek görünüm.
final class Mirror {
    let device: Device
    let webView: WKWebView
    let page: PageBox
    private let delegate: TabDelegate

    init(device: Device, tab: Tab, configuration: WKWebViewConfiguration) {
        self.device = device
        webView = WebEngine.makeWebView(configuration: configuration)
        page = PageBox(webView)
        delegate = TabDelegate(tab: tab, isMirror: true)
        webView.navigationDelegate = delegate
        webView.uiDelegate = delegate
    }

    func discard() {
        Inspector.close(for: webView)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
        page.removeFromSuperview()
    }
}

/// Seçilen boyutları yan yana, hepsi pencereye sığacak ortak bir ölçekle gösterir.
struct DeviceStage: View {
    let tab: Tab
    private static let gap: CGFloat = 20
    private static let labelHeight: CGFloat = 26

    var body: some View {
        VStack(spacing: 0) {
            bar
            Divider()
            GeometryReader { g in
                let scale = Self.scale(for: tab.devices, in: g.size)
                ScrollView([.horizontal, .vertical]) {
                    HStack(alignment: .top, spacing: Self.gap) {
                        ForEach(tab.devices) { device in screen(device, scale) }
                    }
                    .padding(Self.gap)
                    .frame(minWidth: g.size.width, minHeight: g.size.height)
                }
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    static func scale(for devices: [Device], in area: CGSize) -> CGFloat {
        let count = CGFloat(devices.count)
        let width = devices.reduce(0) { $0 + $1.size.width }
        let height = devices.map(\.size.height).max() ?? 1
        let fit = min((area.width - gap * (count + 1)) / max(width, 1), (area.height - gap * 2 - labelHeight) / height)
        return min(1, max(0.25, fit))
    }

    @ViewBuilder private func screen(_ device: Device, _ scale: CGFloat) -> some View {
        if let page = tab.page(for: device) {
            VStack(spacing: 6) {
                Text(verbatim: "\(device.name)  \(Int(device.size.width))×\(Int(device.size.height))"
                     + (scale < 1 ? "  %\(Int(scale * 100))" : ""))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).frame(height: Self.labelHeight - 6)
                WebContainer(page: page)
                    .frame(width: device.size.width * scale, height: device.size.height * scale)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
            }
            // Küçültme sayfa yakınlaştırmasıyla yapılır; sayfa yine tam cihaz genişliğini görür.
            .onChange(of: scale, initial: true) { page.webView?.pageZoom = scale }
            .onChange(of: ObjectIdentifier(page)) { page.webView?.pageZoom = scale }
        }
    }

    private var bar: some View {
        HStack(spacing: 6) {
            ForEach(Device.allCases) { device in
                let isOn = tab.devices.contains(device)
                Button { tab.toggle(device) } label: {
                    Label(device.name, systemImage: device.symbol)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(isOn ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer()
            IconButton("xmark", "Ekran boyutlarını kapat") { tab.setDevices([]) }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
