import AppKit
import Observation

enum SearchEngine: String, Codable, CaseIterable, Identifiable {
    case google, duckduckgo, bing, yandex
    var id: Self { self }

    var name: String {
        switch self {
        case .google: "Google"
        case .duckduckgo: "DuckDuckGo"
        case .bing: "Bing"
        case .yandex: "Yandex"
        }
    }

    /// Aranan metin sonuna eklenir.
    var prefix: String {
        switch self {
        case .google: "https://www.google.com/search?q="
        case .duckduckgo: "https://duckduckgo.com/?q="
        case .bing: "https://www.bing.com/search?q="
        case .yandex: "https://yandex.com.tr/search/?text="
        }
    }

    /// Yazarken arama önerisi veren adres; metin sonuna eklenir.
    var suggestPrefix: String {
        switch self {
        case .google: "https://suggestqueries.google.com/complete/search?client=firefox&ie=utf-8&oe=utf-8&hl=\(Locale.current.language.languageCode?.identifier ?? "tr")&q="
        case .duckduckgo: "https://duckduckgo.com/ac/?type=list&q="
        case .bing: "https://api.bing.com/osjson.aspx?query="
        case .yandex: "https://suggest.yandex.com.tr/suggest-ff.cgi?part="
        }
    }
}

struct Preferences: Codable, Equatable {
    enum Launch: String, Codable { case restore, newTab }
    enum NewTab: String, Codable { case start, blank, custom }
    /// SSH bağlantısının açıldığı yer.
    enum SSHPlace: String, Codable { case tab, panel }
    enum Theme: String, Codable { case system, light, dark }
    enum BarStyle: String, Codable { case both, icon, text }
    /// Yer işareti çubuğunun görünebildiği yerler.
    enum BarPlace: String, Codable, CaseIterable, Identifiable {
        case newTab, search, sites
        var id: Self { self }
        var name: String {
            switch self {
            case .newTab: "Yeni sekmede"
            case .search: "Arama sonuçlarında"
            case .sites: "Sitelerde"
            }
        }
    }

    var launch = Launch.restore
    var newTab = NewTab.start
    var customPage = ""
    var searchEngine = SearchEngine.google
    /// Adres çubuğuna yazılanlar öneri için arama motoruna gönderilir.
    var showsSearchSuggestions = true
    /// Otomatik düzeltme ve tamamlama; kapalıyken yazılan hiç değişmez.
    var correctsTyping = false
    /// Giriş yapınca şifreyi kaydetmeyi sorar.
    var savesPasswords = true
    var theme = Theme.system
    var barPlaces = Set(BarPlace.allCases)
    var barStyle = BarStyle.both
    var sleepEnabled = true
    var sleepMinutes = 15.0
    var showsLocalServers = true
    var formatsJSON = true
    var blocksAds = true
    /// Engellemenin kapalı olduğu siteler (alt alan adları dahil).
    var adsAllowed: Set<String> = []
    var darkPages = false
    /// Karartılmayan siteler: "ornek.com" veya "localhost:3000".
    var darkExceptions: Set<String> = []
    /// Seçme ve kopyalama engelinin kaldırıldığı siteler.
    var copySites: Set<String> = []
    var unlocksCopyEverywhere = false
    /// Boşsa İndirilenler klasörü.
    var downloadFolder = ""
    var asksDownloadLocation = false
    var savesHistory = true
    /// Açılışta yeni sürüm var mı diye bakılır.
    var checksForUpdates = true
    /// Yeni sohbetlerin modeli; son seçilen hatırlanır.
    var chatModel = ClaudeModel.standard.id
    var chatWidth = 380.0
    /// Terminal ve sayfa hızı panelinin genişliği.
    var widePanelWidth = 560.0
    var sshPlace = SSHPlace.tab
    /// Görsel panelinde son seçilen model ve her modelin ayarları.
    var imageModel = ImageModel.nanoBanana.id
    var imageOptions: [String: [String: String]] = [:]
    /// Kullanıcının atladığı sürüm; açılışta bir daha sorulmaz.
    var skippedVersion = ""
    /// 0: süresiz
    var historyDays = 90
    var showsEnvironment = true
    /// Kullanıcının işaretlediği siteler: "ornek.com" veya "localhost:3000".
    var environments: [String: SiteEnvironment] = [:]

    init() {}

    /// Eksik veya tanınmayan alan varsayılana döner; yeni sürümde eski ayarlar kaybolmaz.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        launch = read(.launch, launch)
        newTab = read(.newTab, newTab)
        customPage = read(.customPage, customPage)
        searchEngine = read(.searchEngine, searchEngine)
        showsSearchSuggestions = read(.showsSearchSuggestions, showsSearchSuggestions)
        correctsTyping = read(.correctsTyping, correctsTyping)
        savesPasswords = read(.savesPasswords, savesPasswords)
        theme = read(.theme, theme)
        // Önceki sürümlerde tek bir aç/kapa vardı.
        if let old = try? decoder.container(keyedBy: OldKeys.self).decodeIfPresent(Bool.self, forKey: .showsBookmarkBar), !old { barPlaces = [] }
        barPlaces = read(.barPlaces, barPlaces)
        barStyle = read(.barStyle, barStyle)
        sleepEnabled = read(.sleepEnabled, sleepEnabled)
        showsLocalServers = read(.showsLocalServers, showsLocalServers)
        blocksAds = read(.blocksAds, blocksAds)
        adsAllowed = read(.adsAllowed, adsAllowed)
        darkPages = read(.darkPages, darkPages)
        darkExceptions = read(.darkExceptions, darkExceptions)
        unlocksCopyEverywhere = read(.unlocksCopyEverywhere, unlocksCopyEverywhere)
        copySites = read(.copySites, copySites)
        formatsJSON = read(.formatsJSON, formatsJSON)
        downloadFolder = read(.downloadFolder, downloadFolder)
        asksDownloadLocation = read(.asksDownloadLocation, asksDownloadLocation)
        savesHistory = read(.savesHistory, savesHistory)
        checksForUpdates = read(.checksForUpdates, checksForUpdates)
        skippedVersion = read(.skippedVersion, skippedVersion)
        chatModel = read(.chatModel, chatModel)
        chatWidth = read(.chatWidth, chatWidth)
        widePanelWidth = read(.widePanelWidth, widePanelWidth)
        sshPlace = read(.sshPlace, sshPlace)
        imageModel = read(.imageModel, imageModel)
        imageOptions = read(.imageOptions, imageOptions)
        historyDays = read(.historyDays, historyDays)
        showsEnvironment = read(.showsEnvironment, showsEnvironment)
        environments = read(.environments, environments)
        sleepMinutes = max(0.05, read(.sleepMinutes, sleepMinutes))
    }

    private enum OldKeys: CodingKey { case showsBookmarkBar }

    func barPlace(of url: URL?) -> BarPlace {
        guard let url, url != newTabURL else { return .newTab }
        let isSearch = SearchEngine.allCases.contains { e in
            let page = URL(string: e.prefix)!
            func bare(_ u: URL) -> String { (u.host()?.lowercased() ?? "").replacing(/^www\./, with: "") }
            guard bare(page) == bare(url), page.path() == url.path(),
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
            return items.contains { ["q", "text"].contains($0.name) && $0.value?.isEmpty == false }
        }
        return isSearch ? .search : .sites
    }

    /// Yeni sekmede açılacak adres; yoksa yerleşik sayfa gösterilir.
    var newTabURL: URL? { newTab == .custom ? AddressParser.url(for: customPage, engine: searchEngine) : nil }
}

/// Bütün profillerin paylaştığı ayarlar. Her değişiklik hemen diske yazılır.
@Observable
final class AppSettings {
    var values: Preferences {
        didSet {
            guard values != oldValue else { return }
            do { try file?.save(values) } catch { NSLog("Ayarlar kaydedilemedi: \(error)") }
        }
    }
    @ObservationIgnored private let file: JSONFile<Preferences>?

    init(file: JSONFile<Preferences>? = nil) {
        self.file = file
        if let saved = file?.load() {
            values = saved
        } else {
            values = Preferences()
            // Önceki sürümde süre `defaults` ile veriliyordu.
            let old = UserDefaults.standard.double(forKey: "sleepMinutes")
            if file != nil, old > 0 { values.sleepMinutes = old }
        }
    }

    var appearance: NSAppearance? {
        switch values.theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
