import AppKit
import Observation
import SwiftUI
import WebKit

struct Profile: Codable, Identifiable, Equatable {
    /// İlk profil WebKit'in varsayılan deposunu kullanır; önceki sürümde açılan oturumlar korunur.
    static let firstID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    static let palette = ["#1E3A5F", "#3B2A5C", "#5C2A3E", "#1F4D3F", "#5A3A1C", "#BFD9F2", "#D9CCF0", "#F5CEDA", "#C9E8D5", "#F5DEB8"]

    var id = UUID()
    var name: String
    /// Pencerenin arka plan rengi; nil ise sistem rengi.
    var colorHex: String?

    var color: Color? { colorHex.flatMap(Color.init(hex:)) }
}

/// Profiller ve pencereleri. Her profil ayrı bir WebKit deposu (çerez, oturum, önbellek, site verisi)
/// ve ayrı bir klasör (sekmeler, yer işaretleri, ikonlar) kullanır.
@Observable
final class ProfileManager: NSObject, NSWindowDelegate {
    private struct Saved: Codable {
        var profiles: [Profile]
        var open: [Profile.ID]
        /// Silinmiş ama deposu henüz kaldırılamamış profiller.
        var toRemove: [Profile.ID]?
    }

    private(set) var profiles: [Profile] = []
    /// Geçici pencereler; hiçbir yere kaydedilmez.
    private var temporary: [Profile] = []
    private(set) var currentID: Profile.ID?
    private var browsers: [Profile.ID: Browser] = [:]
    let settings: AppSettings
    @ObservationIgnored let blocker: ContentBlocker
    @ObservationIgnored private var lastLook: PageLook?
    @ObservationIgnored private var aboutWindow: NSWindow?
    let localServers = LocalServers()
    let updater: Updater
    let claude: ClaudeAccount

    @ObservationIgnored private var openIDs: [Profile.ID] = []
    @ObservationIgnored private(set) var toRemove: [Profile.ID] = []
    @ObservationIgnored private var windows: [Profile.ID: NSWindow] = [:]
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let file: JSONFile<Saved>
    @ObservationIgnored private var settingsWindow: NSWindow?
    @ObservationIgnored private var libraryWindow: NSWindow?
    @ObservationIgnored private var libraryID: Profile.ID?

    init(root: URL, vault: KeyVault? = nil) {
        self.root = root
        settings = AppSettings(file: JSONFile(url: root.appending(path: "ayarlar.json")))
        blocker = ContentBlocker(settings: settings)
        updater = Updater(settings: settings)
        claude = ClaudeAccount(vault: vault ?? KeychainVault(root: root))
        file = JSONFile(url: root.appending(path: "profiller.json"))
        super.init()
        if let saved = file.load(), !saved.profiles.isEmpty {
            profiles = saved.profiles
            toRemove = saved.toRemove ?? []
            openIDs = saved.open.filter { id in saved.profiles.contains { $0.id == id } }
        } else {
            profiles = recoverProfiles()
            save()
        }
    }

    /// Profil listesi yoksa: önceki sürümün dosyalarını ilk profile taşır, sahipsiz profil klasörlerini geri alır.
    private func recoverProfiles() -> [Profile] {
        let fm = FileManager.default
        let first = folder(Profile.firstID)
        for name in ["oturum.json", "yer-isaretleri.json"] {
            let old = root.appending(path: name), new = first.appending(path: name)
            guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { continue }
            try? fm.createDirectory(at: first, withIntermediateDirectories: true)
            try? fm.moveItem(at: old, to: new)
        }
        let names = (try? fm.contentsOfDirectory(atPath: root.appending(path: "profiller").path)) ?? []
        let others = names.compactMap(UUID.init(uuidString:)).filter { $0 != Profile.firstID }
        return [Profile(id: Profile.firstID, name: "Kişisel")]
            + others.enumerated().map { Profile(id: $1, name: "Kurtarılan \($0 + 1)") }
    }

    private func folder(_ id: Profile.ID) -> URL { root.appending(path: "profiller/\(id.uuidString)") }

    private func save() {
        do { try file.save(Saved(profiles: profiles, open: openIDs, toRemove: toRemove)) } catch { NSLog("Profiller kaydedilemedi: \(error)") }
    }

    func profile(_ id: Profile.ID) -> Profile? { (profiles + temporary).first { $0.id == id } }

    // MARK: Tarayıcı durumu

    var current: Browser? { currentID.flatMap { browsers[$0] } }

    private static func dataStore(_ id: Profile.ID) -> WKWebsiteDataStore {
        id == Profile.firstID ? .default() : WKWebsiteDataStore(forIdentifier: id)
    }

    /// Çerez kopyalanabilecek öbür profiller; penceresi kapalı olanlar da dahil.
    func cookieTargets(excluding browser: Browser) -> [(profile: Profile, store: WKWebsiteDataStore)] {
        (profiles + temporary).compactMap { p in
            if let open = browsers[p.id] { return open === browser ? nil : (p, open.configuration.websiteDataStore) }
            return isTemporary(p.id) ? nil : (p, Self.dataStore(p.id))
        }
    }

    func browser(for id: Profile.ID) -> Browser {
        if let b = browsers[id] { return b }
        if temporary.contains(where: { $0.id == id }) {
            let b = Browser(settings: settings, isTemporary: true,     // depo yalnızca bellekte
                            chats: ChatStore(account: claude, settings: settings))
            blocker.attach(b.configuration.userContentController)
            browsers[id] = b
            return b
        }
        let dir = folder(id)
        let configuration = WebEngine.makeConfiguration(store: Self.dataStore(id))
        blocker.attach(configuration.userContentController)
        let b = Browser(
            sessionFile: JSONFile(url: dir.appending(path: "oturum.json")),
            bookmarks: BookmarkStore(file: JSONFile(url: dir.appending(path: "yer-isaretleri.json"))),
            favicons: FaviconStore(folder: dir.appending(path: "ikonlar")),
            settings: settings,
            history: HistoryStore(file: dir.appending(path: "gecmis.sqlite")),
            downloads: DownloadStore(file: JSONFile(url: dir.appending(path: "indirmeler.json")), settings: settings),
            zoomFile: JSONFile(url: dir.appending(path: "yakinlastirma.json")),
            start: StartStore(file: JSONFile(url: dir.appending(path: "yeni-sekme.json")),
                              favorites: BookmarkStore(file: JSONFile(url: dir.appending(path: "favoriler.json")))),
            chats: ChatStore(folder: dir.appending(path: "sohbetler"), account: claude, profile: id, settings: settings),
            configuration: configuration
        )
        if settings.values.historyDays > 0 { b.history.removeOlder(than: .now - Double(settings.values.historyDays) * 86400) }
        browsers[id] = b
        return b
    }

    /// Penceresi açık olan profiller.
    var openBrowsers: [(profile: Profile, browser: Browser)] {
        (profiles + temporary).compactMap { p in browsers[p.id].map { (p, $0) } }
    }

    private struct PageLook {
        let dark: Bool, darkExceptions: Set<String>, copyEverywhere: Bool, copySites: Set<String>
    }

    /// Engelleme, karartma ve kopyalama ayarlarını açık bütün pencerelere uygular; ayar değişince yeniden çalışır.
    func followPageSettings() {
        let now = withObservationTracking {
            let v = settings.values
            return PageLook(dark: v.darkPages, darkExceptions: v.darkExceptions, copyEverywhere: v.unlocksCopyEverywhere, copySites: v.copySites)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followPageSettings() }
        }
        if let last = lastLook {
            if last.dark != now.dark || last.darkExceptions != now.darkExceptions { browsers.values.forEach { $0.darkPagesChanged() } }
            if last.copyEverywhere != now.copyEverywhere || last.copySites != now.copySites { browsers.values.forEach { $0.copyUnlockChanged() } }
        }
        lastLook = now
        Task { await blocker.refresh() }
    }

    func saveSessions() {
        browsers.values.forEach {
            $0.saveSession()
            $0.chats.stopAll()
        }
    }

    // MARK: Düzenleme

    @discardableResult
    func add(name: String, colorHex: String? = nil) -> Profile {
        let unused = Profile.palette.first { hex in !profiles.contains { $0.colorHex == hex } }
        let p = Profile(name: name, colorHex: colorHex ?? unused ?? Profile.palette[0])
        profiles.append(p)
        save()
        return p
    }

    func update(_ profile: Profile) {
        guard let i = profiles.firstIndex(where: { $0.id == profile.id }), profiles[i] != profile else { return }
        profiles[i] = profile
        save()
    }

    /// Profili bütün site verisiyle siler. Klasörü (yer işaretleri dahil) Çöp Sepeti'ne gider.
    func delete(_ id: Profile.ID) async {
        guard profiles.count > 1, profiles.contains(where: { $0.id == id }) else { return }
        profiles.removeAll { $0.id == id }
        openIDs.removeAll { $0 == id }
        if windows.isEmpty == false, windows.count == 1, windows[id] != nil { openWindow(profiles[0].id) }
        browsers[id]?.shutDown(saving: false)
        browsers[id] = nil
        windows[id]?.close()
        save()
        let dir = folder(id)
        if FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.trashItem(at: dir, resultingItemURL: nil)
        }

        await claude.remove(for: id)

        // İçerik hemen silinir; bu, depo kullanımdayken de çalışır.
        let store = Self.dataStore(id)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        if id != Profile.firstID {
            toRemove.append(id)
            save()
        }
    }

    /// Silinmiş profillerin boş depolarını kaldırır. WebKit, depo kullanımdayken izin vermediği için
    /// açılışta, hiçbir sayfa yüklenmeden çağrılır.
    func removeLeftoverStores() async {
        for id in toRemove where (try? await WKWebsiteDataStore.remove(forIdentifier: id)) != nil {
            toRemove.removeAll { $0 == id }
        }
        save()
    }

    // MARK: Pencereler

    /// Son kapanışta açık olan profilleri geri açar.
    func openInitialWindows() {
        let ids = openIDs.isEmpty ? [profiles[0].id] : openIDs
        ids.forEach(openWindow)
    }

    func openWindow(_ id: Profile.ID) {
        guard profile(id) != nil else { return }
        if let w = windows[id] { return w.makeKeyAndOrderFront(nil) }

        let browser = browser(for: id)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.tabbingMode = .disallowed
        w.isRestorable = false          // sekmeleri kendimiz geri getiriyoruz
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.contentMinSize = NSSize(width: 520, height: 360)
        w.delegate = self
        let host = NSHostingView(rootView: ContentView(profileID: id, onTitle: { [weak w] in w?.title = $0 })
            .environment(browser).environment(self))
        host.sizingOptions = []
        w.contentView = host
        w.center()
        if let other = windows.values.first { w.setFrameTopLeftPoint(NSPoint(x: other.frame.minX + 30, y: other.frame.maxY - 30)) }
        if !isTemporary(id) { w.setFrameAutosaveName("profil-\(id.uuidString)") }

        windows[id] = w
        if !isTemporary(id), !openIDs.contains(id) { openIDs.append(id) }
        save()
        currentID = id
        w.makeKeyAndOrderFront(nil)
        browser.startSleepTimer()
    }

    /// Yeni bir kullanıcı gibi başlayan pencere; her biri diğerlerinden de ayrıdır.
    func openTemporaryWindow() { openWindow(addTemporary().id) }

    func addTemporary() -> Profile {
        let p = Profile(name: "Geçici", colorHex: "#2E2E38")
        temporary.append(p)
        return p
    }

    private func isTemporary(_ id: Profile.ID) -> Bool { temporary.contains { $0.id == id } }

    private func id(of window: Any?) -> Profile.ID? {
        windows.first { $0.value === window as? NSWindow }?.key
    }

    func isBrowserWindow(_ window: NSWindow) -> Bool { id(of: window) != nil }

    func closeCurrentWindow() { currentID.flatMap { windows[$0] }?.performClose(nil) }

    func windowDidBecomeKey(_ n: Notification) {
        if let id = id(of: n.object) { currentID = id }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let id = id(of: sender), let browser = browsers[id] else { return true }
        return Self.confirmStopping(browser.downloads.running.count)
    }

    /// Süren indirme varsa sorar. `true`: kapatılabilir.
    static func confirmStopping(_ count: Int) -> Bool {
        guard count > 0 else { return true }
        let a = NSAlert()
        a.messageText = count == 1 ? "Bir indirme sürüyor" : "\(count) indirme sürüyor"
        a.informativeText = "Kapatırsan yarıda kalır."
        a.addButton(withTitle: "Beklemeye Devam Et")
        a.addButton(withTitle: "Kapat").hasDestructiveAction = true
        return a.runModal() == .alertSecondButtonReturn
    }

    var runningDownloads: Int { browsers.values.reduce(0) { $0 + $1.downloads.running.count } }

    func windowWillClose(_ n: Notification) {
        guard let id = id(of: n.object) else { return }
        windows[id] = nil
        // Son pencere kapanınca uygulama da kapanır; o profil açılışta geri gelsin.
        if windows.keys.contains(where: { !isTemporary($0) }) { openIDs.removeAll { $0 == id } }
        save()
        if let library = libraryWindow, libraryID == id { library.contentView = nil; library.close() }
        browsers[id]?.shutDown(saving: true)
        browsers[id] = nil
        temporary.removeAll { $0.id == id }
        if currentID == id { currentID = windows.keys.first }
    }

    // MARK: Ayarlar penceresi

    func showSettings(_ page: SettingsPage? = nil) {
        if settingsWindow == nil {
            settingsWindow = Self.panelWindow("Ayarlar", width: 720, height: 520)
        }
        if page != nil || settingsWindow?.isVisible != true {
            settingsWindow?.contentView = NSHostingView(rootView: SettingsView(page: page ?? .general).environment(self))
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Öndeki profilin çerezleri ve site verileri.
    func showLibrary(_ page: LibraryPage) {
        guard let id = currentID, let browser = browsers[id] else { return }
        let w = libraryWindow ?? Self.panelWindow("Site Verisi", width: 900, height: 600)
        libraryWindow = w
        libraryID = id
        w.contentView = NSHostingView(rootView: LibraryView(page: page, profileName: profile(id)?.name ?? "")
            .environment(browser).environment(self))
        w.makeKeyAndOrderFront(nil)
    }

    /// Yeni sürüm varsa öndeki pencerede sorar.
    func askForUpdateAtLaunch() async {
        guard await updater.checkAtLaunch(), let window = currentID.flatMap({ windows[$0] }) ?? windows.values.first, window.attachedSheet == nil else { return }
        let sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = NSHostingView(rootView: UpdatePrompt(updater: updater) { [weak window, weak sheet] in
            if let sheet { window?.endSheet(sheet) }
        })
        // Yoksa macOS, soru açıkken uygulamanın kapanmasına (⌘Q ve güncelleme sonrası yeniden başlatma) izin vermez.
        sheet.preventsApplicationTerminationWhenModal = false
        window.beginSheet(sheet, completionHandler: nil)
    }

    func checkForUpdates() {
        showAbout()
        Task { await updater.check() }
    }

    func showAbout() {
        if aboutWindow == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "WoxBrowser Hakkında"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.isRestorable = false
            let view = NSHostingView(rootView: AboutView(updater: updater).ignoresSafeArea())
            w.contentView = view
            w.setContentSize(view.fittingSize)
            w.center()
            aboutWindow = w
        }
        aboutWindow?.makeKeyAndOrderFront(nil)
    }

    private static func panelWindow(_ title: String, width: CGFloat, height: CGFloat) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.contentMinSize = NSSize(width: 640, height: 420)
        w.center()
        return w
    }

    func askForNewProfile() {
        let a = NSAlert()
        a.messageText = "Yeni Profil"
        a.informativeText = "Kendi oturumları, sekmeleri ve yer işaretleri olur. Rengini Ayarlar'dan değiştirebilirsin."
        a.addButton(withTitle: "Oluştur")
        a.addButton(withTitle: "Vazgeç")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Örn. İş"
        a.accessoryView = field
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        openWindow(add(name: name.isEmpty ? "Profil \(profiles.count + 1)" : name).id)
    }
}
