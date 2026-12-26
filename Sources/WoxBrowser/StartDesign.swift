import SwiftUI

/// Yeni sekme sayfasının görünümü. Her profilin kendi ayarı vardır.
struct StartDesign: Codable, Equatable {
    enum CardSize: String, Codable, CaseIterable, Identifiable {
        case small, medium, large
        var id: Self { self }
        var name: String { switch self { case .small: "Küçük"; case .medium: "Orta"; case .large: "Büyük" } }
        var side: CGFloat { switch self { case .small: 48; case .medium: 60; case .large: 76 } }
        var width: CGFloat { side + 36 }
    }

    /// "#RRGGBB"; yoksa profil rengi.
    var color: String?
    var isGradient = false
    var showsTitle = true
    var showsSearch = true
    var showsFavorites = true
    var showsBookmarks = true
    var cardSize = CardSize.medium
    var quickLinks = Set(QuickLink.allCases)
    var showsWidgets = true
    /// Açık widget'lar, sayfadaki sırasıyla. İlk açılışta internet gerektirmeyen ikisi gelir.
    var widgets: [WidgetKind] = [.clockDigital, .calendarDay]
    var widgetOptions = WidgetOptions()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        color = (try? c.decodeIfPresent(String.self, forKey: .color)) ?? nil
        isGradient = read(.isGradient, isGradient)
        showsTitle = read(.showsTitle, showsTitle)
        showsSearch = read(.showsSearch, showsSearch)
        showsFavorites = read(.showsFavorites, showsFavorites)
        showsBookmarks = read(.showsBookmarks, showsBookmarks)
        cardSize = read(.cardSize, cardSize)
        quickLinks = read(.quickLinks, quickLinks)
        showsWidgets = read(.showsWidgets, showsWidgets)
        // Tanınmayan bir widget öbürlerini götürmesin.
        if let raw = try? c.decodeIfPresent([String].self, forKey: .widgets) { widgets = raw.compactMap(WidgetKind.init) }
        widgetOptions = read(.widgetOptions, widgetOptions)
    }

    static let palette = ["#101014", "#1E293B", "#1E3A5F", "#14463C", "#4A2545", "#5B2B1F", "#F5F1E8", "#DCE8F2", "#E3EDDD", "#F4DDDD"]
}

/// Yeni sekmenin sağ üstündeki kısa bağlantılar.
enum QuickLink: String, Codable, CaseIterable, Identifiable {
    case gmail, drive, meet
    var id: Self { self }
    var name: String { switch self { case .gmail: "Gmail"; case .drive: "Drive"; case .meet: "Meet" } }
    var url: URL {
        switch self {
        case .gmail: URL(string: "https://mail.google.com/")!
        case .drive: URL(string: "https://drive.google.com/")!
        case .meet: URL(string: "https://meet.google.com/")!
        }
    }
}

@Observable
final class StartStore {
    var design: StartDesign {
        didSet {
            guard design != oldValue else { return }
            do { try file?.save(design) } catch { NSLog("Yeni sekme görünümü kaydedilemedi: \(error)") }
        }
    }
    /// Favori kartları; yer işaretlerinden ayrı bir listedir.
    let favorites: BookmarkStore
    @ObservationIgnored private let file: JSONFile<StartDesign>?

    init(file: JSONFile<StartDesign>? = nil, favorites: BookmarkStore = BookmarkStore()) {
        self.file = file
        self.favorites = favorites
        design = file?.load() ?? StartDesign()
    }
}

/// Neyin görüneceğini seçen anahtarlar; hem tasarım kutusunda hem Ayarlar'da.
struct StartToggles: View {
    @Bindable var start: StartStore
    @Bindable var settings: AppSettings

    var body: some View {
        Toggle("Başlık", isOn: $start.design.showsTitle)
        Toggle("Arama kutusu", isOn: $start.design.showsSearch)
        Toggle("Widget'lar", isOn: $start.design.showsWidgets)
        Toggle("Favori kartları", isOn: $start.design.showsFavorites)
        Toggle("Yer işareti kartları", isOn: $start.design.showsBookmarks)
        Toggle("Çalışan yerel sunucular", isOn: $settings.values.showsLocalServers)
        ForEach(QuickLink.allCases) { link in
            Toggle("\(link.name) bağlantısı", isOn: Binding { start.design.quickLinks.contains(link) } set: { on in
                if on { start.design.quickLinks.insert(link) } else { start.design.quickLinks.remove(link) }
            })
        }
    }
}

/// Yeni sekmenin sağ altındaki tasarım düğmesinin kutusu.
struct StartDesigner: View {
    @Bindable var start: StartStore
    let settings: AppSettings
    let openWidgets: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Yeni Sekmeyi Düzenle").font(.system(size: 16, weight: .semibold))
            VStack(alignment: .leading, spacing: 12) {
                Text("Renk").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 10), count: 6), alignment: .leading, spacing: 10) {
                    swatch(nil)
                    ForEach(StartDesign.palette, id: \.self) { swatch($0) }
                    ColorPicker("Başka renk", selection: Binding { start.design.color.flatMap { Color(hex: $0) } ?? .gray } set: { start.design.color = $0.hex }, supportsOpacity: false)
                        .labelsHidden().help("Başka renk")
                }
                Toggle("Yumuşak renk geçişi", isOn: $start.design.isGradient).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Text("Göster").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                StartToggles(start: start, settings: settings)
                Button("Widget'ları Seç ve Ayarla…", action: openWidgets)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("Kart boyutu").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                Picker("Kart boyutu", selection: $start.design.cardSize) { ForEach(StartDesign.CardSize.allCases) { Text($0.name).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
            }
            Button("Varsayılana Dön") { start.design = StartDesign() }.disabled(start.design == StartDesign())
        }
        .toggleStyle(WideSwitch())
        .font(.system(size: 14))
        .padding(22)
        .frame(width: 310)
    }

    private func swatch(_ hex: String?) -> some View {
        let isOn = start.design.color == hex
        return Button { start.design.color = hex } label: {
            Group {
                if let hex { Circle().fill(Color(hex: hex)!) } else { Image(systemName: "circle.slash").resizable().foregroundStyle(.secondary) }
            }
            .frame(width: 28, height: 28)
            .overlay { Circle().strokeBorder(.primary.opacity(0.2)) }
            .padding(3)
            .overlay { if isOn { Circle().strokeBorder(.tint, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .help(hex == nil ? "Profilin rengi" : "")
        .accessibilityLabel(hex.map { "Renk \($0)" } ?? "Profilin rengi")
    }
}

/// Yazı solda, anahtar sağda.
private struct WideSwitch: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        HStack {
            c.label
            Spacer()
            Toggle("", isOn: c.$isOn).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
        .accessibilityElement(children: .combine)
    }
}
