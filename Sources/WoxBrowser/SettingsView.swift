import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "Genel", appearance = "Görünüm", widgets = "Widget'lar", tabs = "Sekmeler", bookmarks = "Yer İşaretleri", apps = "Uygulamalar", permissions = "Site İzinleri", profiles = "Profiller",
         claude = "Claude", wiro = "Görsel AI", developer = "Geliştirici", backup = "Yedekleme"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .widgets: "square.grid.2x2"
        case .tabs: "square.on.square"
        case .bookmarks: "star"
        case .apps: "arrow.down.app"
        case .permissions: "hand.raised"
        case .profiles: "person.2"
        case .claude: "sparkles"
        case .wiro: "photo"
        case .developer: "hammer"
        case .backup: "externaldrive"
        }
    }
}

struct SettingsView: View {
    @State var page: SettingsPage
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: Binding(get: { page }, set: { page = $0 ?? page })) { p in
                Label(p.rawValue, systemImage: p.symbol).tag(p)
            }
            .navigationSplitViewColumnWidth(180)
        } detail: {
            @Bindable var settings = manager.settings
            Group {
                switch page {
                case .general: GeneralSettings(settings: settings)
                case .appearance: AppearanceSettings(settings: settings)
                case .widgets: WidgetSettings()
                case .tabs: TabSettings(settings: settings)
                case .bookmarks: BookmarkSettings()
                case .apps: WebAppSettings()
                case .permissions: SitePermissionSettings()
                case .profiles: ProfileSettings()
                case .claude: ClaudeSettings()
                case .wiro: WiroSettings()
                case .developer: DeveloperSettings(settings: settings)
                case .backup: BackupSettings()
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct GeneralSettings: View {
    @Environment(ProfileManager.self) private var manager
    @Bindable var settings: AppSettings

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = DownloadStore.folder(settings)
        if panel.runModal() == .OK, let url = panel.url { settings.values.downloadFolder = url.path }
    }

    var body: some View {
        Form {
            Section("Açılış") {
                DefaultBrowserRow()
                Picker("Uygulama açılınca", selection: $settings.values.launch) {
                    Text("Kaldığım sekmeler gelsin").tag(Preferences.Launch.restore)
                    Text("Yeni sekme açılsın").tag(Preferences.Launch.newTab)
                }
            }
            Section {
                Toggle("Açılışta yeni sürüm var mı bak", isOn: $settings.values.checksForUpdates)
            } header: { Text("Güncelleme") } footer: { Text("Yalnızca GitHub'daki sürüm sayfasına bakılır.") }
            Section("Yeni sekme") {
                Picker("Yeni sekmede göster", selection: $settings.values.newTab) {
                    Text("Başlangıç sayfası").tag(Preferences.NewTab.start)
                    Text("Boş sayfa").tag(Preferences.NewTab.blank)
                    Text("Belirli bir adres").tag(Preferences.NewTab.custom)
                }
                if settings.values.newTab == .custom {
                    TextField("Adres", text: $settings.values.customPage, prompt: Text("ornek.com"))
                }
            }
            Section("İndirmeler") {
                LabeledContent("Klasör") {
                    HStack {
                        Text(DownloadStore.folder(settings).lastPathComponent).foregroundStyle(.secondary)
                        Button("Değiştir…", action: chooseFolder)
                    }
                }
                Toggle("Her seferinde nereye kaydedileceğini sor", isOn: $settings.values.asksDownloadLocation)
            }
            Section {
                Toggle("Giriş yapınca şifreyi kaydetmeyi sor", isOn: $settings.values.savesPasswords)
                LabeledContent("Kayıtlı şifreler") {
                    Button("Şifreleri Aç") {
                        guard let browser = manager.current else { return }
                        browser.show(.passwords)
                        manager.show(browser)
                    }
                    .disabled(manager.current?.isTemporary != false)
                }
            } header: { Text("Şifreler") } footer: {
                Text("Şifrelerin yalnızca bu Mac'te, güvenlik çipine bağlı olarak şifreli durur. İlk kullanımda Touch ID ya da Mac parolan sorulur; Mac kilitlenince yeniden sorulur.")
            }
            Section("Geçmiş") {
                Toggle("Gezinme geçmişini tut", isOn: $settings.values.savesHistory)
                Picker("Saklama süresi", selection: $settings.values.historyDays) {
                    Text("1 hafta").tag(7)
                    Text("1 ay").tag(30)
                    Text("3 ay").tag(90)
                    Text("1 yıl").tag(365)
                    Text("Süresiz").tag(0)
                }
                .disabled(!settings.values.savesHistory)
            }
            Section {
                Toggle("Reklamları ve izleyicileri engelle", isOn: $settings.values.blocksAds)
                SiteExceptions(title: "engelleme kapalı", sites: $settings.values.adsAllowed)
            } header: { Text("Reklam engelleme") } footer: {
                Text("Yaygın reklam ve izleme ağlarını kapsar. Bir site bozulursa Araçlar menüsünden yalnızca o sitede kapat.")
            }
            Section {
                Picker("Arama motoru", selection: $settings.values.searchEngine) {
                    ForEach(SearchEngine.allCases) { Text($0.name).tag($0) }
                }
                Toggle("Yazarken arama önerileri göster", isOn: $settings.values.showsSearchSuggestions)
            } header: { Text("Arama") } footer: {
                Text("Öneriler için adres çubuğuna yazdığın aramalar seçtiğin arama motoruna gönderilir. Kapalıyken yalnızca geçmişin ve yer işaretlerin önerilir.")
            }
            Section {
                Toggle("Otomatik düzeltme ve tamamlama", isOn: $settings.values.correctsTyping)
            } header: { Text("Yazma") } footer: {
                Text("Kapalıyken yazdığın metin kendiliğinden değişmez. Açıkken Sistem Ayarları › Klavye'deki seçimlerin geçerli olur.")
            }
        }
    }
}

private struct AppearanceSettings: View {
    @Environment(ProfileManager.self) private var manager
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("Tema", selection: $settings.values.theme) {
                    Text("Sistem").tag(Preferences.Theme.system)
                    Text("Açık").tag(Preferences.Theme.light)
                    Text("Koyu").tag(Preferences.Theme.dark)
                }
                .pickerStyle(.segmented)
            }
            Section {
                Toggle("Sayfaları karart", isOn: $settings.values.darkPages)
                SiteExceptions(title: "karartma kapalı", sites: $settings.values.darkExceptions)
            } header: { Text("Web sayfaları") } footer: {
                Text("Koyu görünümü olan siteler kendi renkleriyle açılır, olmayanların renkleri çevrilir.")
            }
            Section {
                Toggle("Her sitede kopyalamaya izin ver", isOn: $settings.values.unlocksCopyEverywhere)
                SiteExceptions(title: "kopyalama açık", sites: $settings.values.copySites)
            } header: { Text("Kopyalama") } footer: {
                Text("Seçmeyi, kopyalamayı ve sağ tıklamayı engelleyen sitelerde engeli kaldırır. Tek bir site için Araçlar menüsünü kullan; bazı çevrimiçi belge düzenleyiciler her sitede açıkken aksayabilir.")
            }
            Section("Yer işareti çubuğu") {
                BarPlaceToggles(settings: settings, hasIcons: false)
                BarStylePicker(settings: settings, hasIcons: false).disabled(settings.values.barPlaces.isEmpty)
            }
            if let browser = manager.current, !browser.isTemporary {
                Section {
                    StartToggles(start: browser.start, settings: settings)
                } header: { Text("Yeni sekme sayfası") } footer: {
                    Text("Renk ve kart boyutu için yeni sekmenin sağ altındaki tasarım düğmesine bas. Her profilin görünümü ayrıdır.")
                }
            }
        }
    }
}

private struct TabSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Kullanılmayan sekmeleri uyut", isOn: $settings.values.sleepEnabled)
                Picker("Uyutma süresi", selection: $settings.values.sleepMinutes) {
                    let options: [Double] = [5, 15, 30, 60, 120]
                    ForEach(options, id: \.self) { Text("\(Int($0)) dakika").tag($0) }
                    if !options.contains(settings.values.sleepMinutes) {
                        Text("\(settings.values.sleepMinutes.formatted()) dakika").tag(settings.values.sleepMinutes)
                    }
                }
                .disabled(!settings.values.sleepEnabled)
            } footer: {
                Text("Uyuyan sekme bellekten çıkar ve tıklanınca yeniden yüklenir. Ses çalan veya doldurulmuş formu olan sekmeler uyutulmaz.")
            }
        }
    }
}

private struct DeveloperSettings: View {
    @Bindable var settings: AppSettings
    @State private var newSite = ""

    private func addSite() {
        let text = newSite.trimmingCharacters(in: .whitespaces)
        guard let key = SiteEnvironment.key(URL(string: text.contains("://") ? text : "https://" + text)) else { return }
        settings.values.environments[key] = .production
        newSite = ""
    }

    var body: some View {
        Form {
            Section("Başlangıç sayfası") {
                Toggle("Çalışan yerel sunucuları göster", isOn: $settings.values.showsLocalServers)
            }
            Section {
                Picker("Bağlantılar", selection: $settings.values.sshPlace) {
                    Text("Sekmede, tam ekran").tag(Preferences.SSHPlace.tab)
                    Text("Sayfanın yanındaki panelde").tag(Preferences.SSHPlace.panel)
                }
            } header: { Text("SSH") } footer: { Text("Sunucuya sağ tıklayıp o seferlik diğer yerde de açabilirsin.") }
            Section("Sayfalar") {
                Toggle("JSON sayfalarını düzenli göster", isOn: $settings.values.formatsJSON)
            }
            Section {
                Toggle("Ortam şeridini göster", isOn: $settings.values.showsEnvironment)
                ForEach(settings.values.environments.keys.sorted(), id: \.self) { key in
                    HStack {
                        Picker(key, selection: Binding(get: { settings.values.environments[key] ?? .hidden },
                                                       set: { settings.values.environments[key] = $0 })) {
                            ForEach(SiteEnvironment.allCases) { Text($0.name).tag($0) }
                        }
                        Button { settings.values.environments[key] = nil } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("\(key) işaretini kaldır")
                    }
                }
                HStack {
                    TextField("Canlı site ekle", text: $newSite, prompt: Text("firma.com")).onSubmit(addSite)
                    Button("Ekle", action: addSite).disabled(newSite.isEmpty)
                }
            } header: { Text("Ortam şeridi") } footer: {
                Text("Yerel adresler yeşil, adında staging veya test geçenler sarı görünür. Canlı siteler tahmin edilemez; buraya ekle ya da sayfadayken çekiç menüsünden işaretle.")
            }
        }
    }
}

/// İç içe klasörler dahil bütün yer işaretlerini düzenler.
private struct BookmarkSettings: View {
    @Environment(ProfileManager.self) private var manager
    @State private var deleting: Bookmark?

    var body: some View {
        if manager.current?.isTemporary == true {
            ContentUnavailableView("Geçici pencerede yer işareti tutulmaz", systemImage: "star.slash")
        } else if let browser = manager.current {
            let store = browser.bookmarks
            VStack(spacing: 0) {
                BookmarkList(store: store) { deleting = $0 }
                Divider()
                HStack {
                    Text("Profil: \(manager.currentID.flatMap(manager.profile)?.name ?? "")").foregroundStyle(.secondary)
                    Spacer()
                    Button("Yeni Klasör…") { BookmarkEditor.newFolder(in: store) }
                    Button("İçe Aktar…") { BookmarkImporter.run(into: browser) }
                }
                .padding(12)
            }
            .environment(browser)
            .confirmationDialog("“\(deleting?.displayName ?? "")” silinsin mi?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { b in
                Button("Sil", role: .destructive) { store.remove(b.id) }
                Button("Vazgeç", role: .cancel) {}
            } message: { b in
                if b.isFolder { Text("İçindeki \(b.linkCount) yer işareti de silinecek.") }
            }
        }
    }
}

struct BookmarkList: View {
    let store: BookmarkStore
    let delete: (Bookmark) -> Void

    var body: some View {
        List(store.items, children: \.children) { row($0) }
            .overlay {
                if store.items.isEmpty { ContentUnavailableView("Yer işareti yok", systemImage: "star") }
            }
    }

    private func row(_ b: Bookmark) -> some View {
        HStack(spacing: 8) {
            if b.isFolder {
                Image(systemName: "folder.fill")
                    .foregroundStyle(b.color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary)).frame(width: 18)
            } else {
                SiteIcon(url: b.url, title: b.title)
            }
            Text(b.displayName).foregroundStyle(b.title.isEmpty ? .secondary : .primary).lineLimit(1)
            Spacer()
            IconMenu {
                if b.isFolder { FolderColorMenu(folder: b, store: store) }
                Button(b.isFolder ? "Yeniden Adlandır…" : "Düzenle…") { BookmarkEditor.edit(b, in: store) }
                BookmarkMoveMenu(item: b, store: store)
                Button("Sil…", role: .destructive) { delete(b) }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("\(b.displayName) seçenekleri")
        }
        .frame(height: 26)
        .contentShape(.rect)
        .bookmarkDrag(b, in: store, length: 26, axis: .vertical)
    }
}

private struct ProfileSettings: View {
    @Environment(ProfileManager.self) private var manager
    @State private var deleting: Profile?

    var body: some View {
        Form {
            ForEach(manager.profiles) { p in
                Section {
                    ProfilePhotoRow(profile: p)
                    TextField("Ad", text: Binding(get: { p.name }, set: { var n = p; n.name = $0; manager.update(n) }))
                    LabeledContent("Arka plan rengi") { swatches(p) }
                    HStack {
                        Button("Pencereyi Aç") { manager.openWindow(p.id) }
                        Spacer()
                        Button("Profili Sil…", role: .destructive) { deleting = p }.disabled(manager.profiles.count == 1)
                    }
                }
            }
            Section {
                Button("Yeni Profil…") { manager.askForNewProfile() }
            } footer: {
                Text("Her profilin çerezleri, oturumları, site verileri, sekmeleri, yer işaretleri ve geçmişi ayrıdır.")
            }
        }
        .confirmationDialog("“\(deleting?.name ?? "")” profili silinsin mi?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { p in
            Button("Profili Sil", role: .destructive) { Task { await manager.delete(p.id) } }
            Button("Vazgeç", role: .cancel) {}
        } message: { _ in
            Text("Sitelerdeki oturumları ve site verileri kalıcı olarak silinir. Sekmeleri, yer işaretleri ve geçmişi Çöp Sepeti'ne taşınır.")
        }
    }

    private func swatches(_ p: Profile) -> some View {
        func set(_ hex: String?) { var n = p; n.colorHex = hex; manager.update(n) }
        return HStack(spacing: 6) {
            Button { set(nil) } label: {
                Image(systemName: "circle.slash").font(.system(size: 18)).foregroundStyle(.secondary)
            }
            .help("Renksiz").accessibilityLabel("Renksiz")
            ForEach(Profile.palette, id: \.self) { hex in
                Button { set(hex) } label: {
                    Circle().fill(Color(hex: hex)!).frame(width: 20, height: 20)
                        .overlay { Circle().strokeBorder(.primary.opacity(p.colorHex == hex ? 1 : 0.2), lineWidth: p.colorHex == hex ? 2 : 1) }
                }
                .accessibilityLabel("Renk \(hex)")
            }
            ColorPicker("Başka renk", selection: Binding(get: { p.color ?? .gray }, set: { set($0.hex) }), supportsOpacity: false)
                .labelsHidden().help("Başka renk")
        }
        .buttonStyle(.plain)
    }
}
