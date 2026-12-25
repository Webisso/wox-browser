import SwiftUI

/// Ayarlar › Widget'lar: her widget'ın önizlemesi, aç-kapa düğmesi ve ortak seçenekler.
struct WidgetSettings: View {
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        if let browser = manager.current, !browser.isTemporary {
            WidgetSettingsForm(start: browser.start, data: manager.widgets, profile: manager.currentID.flatMap(manager.profile)?.name ?? "")
        } else {
            ContentUnavailableView("Geçici pencerede widget yok", systemImage: "square.grid.2x2")
        }
    }
}

private struct WidgetSettingsForm: View {
    @Bindable var start: StartStore
    let data: WidgetData
    let profile: String

    var body: some View {
        Form {
            Section { Toggle("Widget'ları yeni sekmede göster", isOn: $start.design.showsWidgets) } footer: {
                Text("“\(profile)” profilinin ayarları. Yeni sekmede widget'ları sürükleyerek sıralayabilirsin.")
            }
            ForEach(WidgetKind.Group.allCases) { g in
                Section {
                    gallery(g)
                    switch g {
                    case .clock: clock
                    case .weather: WeatherOptions(options: $start.design.widgetOptions, data: data)
                    case .money: money
                    case .calendar: Picker("Haftanın ilk günü", selection: $start.design.widgetOptions.startsOnSunday) { Text("Pazartesi").tag(false); Text("Pazar").tag(true) }
                    }
                } header: { Text(g.rawValue) } footer: {
                    switch g {
                    case .weather: Text("Veri: Open-Meteo.com. Yalnızca aradığın şehrin adı ve seçtiğin şehrin konumu gönderilir.")
                    case .money: Text("Veri: Türkiye Cumhuriyet Merkez Bankası, döviz satış kuru. İş günleri 15.30'da yenilenir.")
                    default: EmptyView()
                    }
                }
            }
        }
        .modifier(WidgetRefresh(kinds: [.moneyList, .weatherNow], city: start.design.widgetOptions.city, data: data))
    }

    private func gallery(_ g: WidgetKind.Group) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(g.kinds) { kind in
                let isOn = start.design.widgets.contains(kind)
                VStack(spacing: 8) {
                    Button { set(kind, !isOn) } label: {
                        WidgetCard(kind: kind, options: start.design.widgetOptions, data: data)
                            .scaleEffect(0.56).frame(width: kind.width * 0.56, height: WidgetKind.side * 0.56)
                            .allowsHitTesting(false)
                            .frame(maxWidth: .infinity).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityHidden(true)
                    Toggle(kind.name, isOn: Binding { isOn } set: { set(kind, $0) }).toggleStyle(.switch).controlSize(.mini)
                }
                .frame(maxWidth: .infinity).padding(10)
                .background(.quaternary.opacity(isOn ? 0.7 : 0.25), in: .rect(cornerRadius: 14))
            }
        }
        .padding(.vertical, 6)
    }

    private func set(_ kind: WidgetKind, _ on: Bool) {
        start.design.widgets.removeAll { $0 == kind }
        if on { start.design.widgets.append(kind) }
    }

    @ViewBuilder private var clock: some View {
        Toggle("24 saat", isOn: $start.design.widgetOptions.is24Hour)
        Toggle("Saniyeyi göster", isOn: $start.design.widgetOptions.showsSeconds)
        LabeledContent("Dünya saatleri") {
            VStack(alignment: .trailing) {
                ForEach(start.design.widgetOptions.worldClocks, id: \.self) { id in
                    removable(WidgetOptions.zoneName(id), canRemove: start.design.widgetOptions.worldClocks.count > 1) { start.design.widgetOptions.worldClocks.removeAll { $0 == id } }
                }
                if start.design.widgetOptions.worldClocks.count < 4 {
                    Menu("Şehir Ekle") {
                        ForEach(WidgetOptions.zones.filter { !start.design.widgetOptions.worldClocks.contains($0.id) }, id: \.id) { z in
                            Button(z.name) { start.design.widgetOptions.worldClocks.append(z.id) }
                        }
                    }
                    .fixedSize()
                }
            }
        }
    }

    private func name(_ code: String) -> String { "\(code) · \(WidgetOptions.currencyNames[code] ?? code)" }
    private var codes: [String] { WidgetOptions.currencyOrder.filter { $0 == "TRY" || data.latest == nil || data.latest?.rates[$0] != nil } }

    @ViewBuilder private var money: some View {
        Picker("Ana para birimi", selection: $start.design.widgetOptions.base) { ForEach(codes, id: \.self) { Text(name($0)).tag($0) } }
        LabeledContent("Gösterilenler") {
            VStack(alignment: .trailing) {
                let list = start.design.widgetOptions.currencies
                ForEach(list, id: \.self) { code in
                    HStack {
                        if code != list.first {
                            Button("Öne al", systemImage: "arrow.up.to.line") { start.design.widgetOptions.currencies = [code] + list.filter { $0 != code } }
                                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("Öne al: “Tek kur” ve “Son günler”de bu gösterilir")
                        }
                        removable(name(code), canRemove: list.count > 1) { start.design.widgetOptions.currencies.removeAll { $0 == code } }
                    }
                }
                if list.count < 4 {
                    Menu("Para Birimi Ekle") {
                        ForEach(codes.filter { !list.contains($0) }, id: \.self) { code in Button(name(code)) { start.design.widgetOptions.currencies.append(code) } }
                    }
                    .fixedSize()
                }
            }
        }
    }

    private func removable(_ text: String, canRemove: Bool, _ remove: @escaping () -> Void) -> some View {
        HStack {
            Text(text)
            Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(!canRemove).accessibilityLabel("\(text) kaldır")
        }
    }
}

private struct WeatherOptions: View {
    @Binding var options: WidgetOptions
    let data: WidgetData
    @State private var query = ""
    @State private var found: [City] = []
    @State private var searched = false

    var body: some View {
        LabeledContent("Şehir") {
            if let city = options.city { Text([city.name, city.region].filter { !$0.isEmpty }.joined(separator: ", ")) } else { Text("Seçilmedi").foregroundStyle(.secondary) }
        }
        TextField("Şehir ara", text: $query, prompt: Text("Örn. İzmir"))
            .task(id: query) {
                searched = false
                guard query.count > 1 else { return found = [] }
                // Her harfte istek gitmesin.
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                let list = await data.searchCity(query)
                guard !Task.isCancelled else { return }
                found = list
                searched = true
            }
        ForEach(found) { c in
            Button {
                options.city = c
                query = ""
                found = []
            } label: {
                HStack { Text(c.name); Text(c.region).foregroundStyle(.secondary); Spacer() }.contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        if searched, found.isEmpty { Text("Şehir bulunamadı.").foregroundStyle(.secondary) }
        Picker("Sıcaklık", selection: $options.usesFahrenheit) { Text("°C").tag(false); Text("°F").tag(true) }.pickerStyle(.segmented)
    }
}
