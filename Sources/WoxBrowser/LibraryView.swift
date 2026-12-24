import SwiftUI

enum LibraryPage: String, CaseIterable, Identifiable {
    case cookies = "Çerezler", storage = "Yerel Depo"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .cookies: "circle.grid.2x2"
        case .storage: "externaldrive"
        }
    }
}

/// Açık sitenin çerez ve depo düzenleyicisi. Hangi site öndeyse onu gösterdiği için ayrı pencerededir.
struct LibraryView: View {
    @State var page: LibraryPage
    let profileName: String
    @Environment(Browser.self) private var browser

    var body: some View {
        NavigationSplitView {
            List(LibraryPage.allCases, selection: Binding(get: { page }, set: { page = $0 ?? page })) { p in
                Label(p.rawValue, systemImage: p.symbol).tag(p)
            }
            .navigationSplitViewColumnWidth(180)
            .safeAreaInset(edge: .bottom) {
                Label(profileName, systemImage: "person.crop.circle.fill")
                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } detail: {
            switch page {
            case .cookies: CookiesPage()
            case .storage: StoragePage()
            }
        }
    }
}

struct HistoryPage: View {
    @Environment(Browser.self) private var browser
    @State private var query = ""
    @State private var limit = 300
    @State private var selection: Set<Int64> = []
    @State private var visits: [HistoryStore.Visit] = []
    @State private var isAsking = false

    var body: some View {
        let days = Dictionary(grouping: visits) { Calendar.current.startOfDay(for: $0.date) }
        VStack(spacing: 0) {
            HStack {
                TextField("Geçmişte ara", text: $query).textFieldStyle(.roundedBorder)
                Button("Seçilenleri Sil") { browser.history.delete(selection); selection = [] }.disabled(selection.isEmpty)
                Button("Temizle…") { isAsking = true }
            }
            .padding(12)
            Divider()
            List(selection: $selection) {
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    Section(Self.name(of: day)) {
                        ForEach(days[day] ?? []) { row($0) }
                    }
                }
                if visits.count == limit { Button("Daha eskileri göster") { limit += 500 } }
            }
            .scrollContentBackground(.hidden)
            .onDeleteCommand { browser.history.delete(selection); selection = [] }
            .overlay {
                if visits.isEmpty {
                    ContentUnavailableView(browser.isTemporary ? "Geçici pencerede geçmiş tutulmaz" : query.isEmpty ? "Geçmiş boş" : "Sonuç yok",
                                           systemImage: "clock")
                }
            }
        }
        .task(id: "\(query)|\(limit)|\(browser.history.revision)") { visits = browser.history.visits(matching: query, limit: limit) }
        .confirmationDialog("Geçmiş temizlensin mi?", isPresented: $isAsking) {
            Button("Son 1 Saat") { browser.history.clear(since: .now - 3600) }
            Button("Bugün") { browser.history.clear(since: Calendar.current.startOfDay(for: .now)) }
            Button("Tümü", role: .destructive) { browser.history.clear() }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("Yalnızca bu profilin geçmişi silinir. Geri alınamaz.") }
    }

    private func row(_ v: HistoryStore.Visit) -> some View {
        HStack(spacing: 10) {
            Text(v.date, format: Self.clock).font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            SiteIcon(url: v.url, title: v.title)
            Button(v.title.isEmpty ? v.url.absoluteString : v.title) { open(v.url) }
                .buttonStyle(.link).foregroundStyle(.primary).lineLimit(1).layoutPriority(1)
            Text(v.url.host(percentEncoded: false) ?? "").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
        }
        .tag(v.id)
        .help(v.url.absoluteString)
        .contextMenu {
            Button("Yeni Sekmede Aç") { browser.newTab(url: v.url) }
            Button("Sil") { browser.history.delete([v.id]) }
        }
    }

    /// Başlığa tıklayınca bu sekmede, ⌘ ile yeni sekmede açar.
    private func open(_ url: URL) {
        if NSEvent.modifierFlags.contains(.command) { browser.newTab(url: url, select: false) } else { browser.active.load(url) }
    }

    static let clock = Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                                timeZone: .autoupdatingCurrent, calendar: .autoupdatingCurrent)

    private static func name(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Bugün" }
        if Calendar.current.isDateInYesterday(day) { return "Dün" }
        return day.formatted(.dateTime.day().month(.wide).year().weekday(.wide).locale(Locale(identifier: "tr")))
    }
}

struct DownloadsPage: View {
    @Environment(Browser.self) private var browser
    @State private var query = ""

    var body: some View {
        let store = browser.downloads
        let items = query.isEmpty ? store.items : store.items.filter { PaletteSearch.fold($0.record.name).contains(PaletteSearch.fold(query)) }
        VStack(spacing: 0) {
            HStack {
                TextField("İndirilenlerde ara", text: $query).textFieldStyle(.roundedBorder)
                Button("Klasörü Aç") { NSWorkspace.shared.open(DownloadStore.folder(browser.settings)) }
                Button("Listeyi Temizle") { store.clearFinished() }
                    .disabled(store.items.allSatisfy(\.isRunning))
                    .help("Dosyalar silinmez")
            }
            .padding(12)
            Divider()
            List(items) { item in
                HStack {
                    DownloadRow(item: item, browser: browser)
                    Text(item.record.date.formatted(.dateTime.day().month().locale(Locale(identifier: "tr"))) + " " + item.record.date.formatted(HistoryPage.clock))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .overlay { if items.isEmpty { ContentUnavailableView("İndirme yok", systemImage: "arrow.down.circle") } }
        }
    }
}
