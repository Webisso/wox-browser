import Foundation
import SQLite3
import WebKit

/// Yedekte ayrı ayrı seçilebilen bölümler.
enum BackupKind: String, Codable, CaseIterable, Identifiable {
    case settings = "ayarlar", look = "gorunum", tabs = "sekmeler", bookmarks = "yer-isaretleri", start = "yeni-sekme", history = "gecmis",
         passwords = "sifreler", siteData = "site-verisi", ssh = "ssh", sql = "sql", chats = "sohbetler", images = "gorseller", claude = "claude", wiro = "wiro"
    var id: Self { self }

    var name: String {
        switch self {
        case .settings: "Ayarlar"
        case .look: "Ad, renk, fotoğraf ve site ikonları"
        case .tabs: "Sekmeler ve sekme grupları"
        case .bookmarks: "Yer işaretleri ve favoriler"
        case .start: "Yeni sekme görünümü ve widget'lar"
        case .history: "Geçmiş ve indirilenler listesi"
        case .passwords: "Kayıtlı şifreler"
        case .siteData: "Site oturumları (çerezler ve yerel veriler)"
        case .ssh: "SSH sunucuları ve şifreleri"
        case .sql: "Veritabanı sunucuları, şifreleri ve kayıtlı sorgular"
        case .chats: "Claude sohbetleri"
        case .images: "Üretilen görseller"
        case .claude: "Claude API anahtarı"
        case .wiro: "Wiro API anahtarı"
        }
    }

    var symbol: String {
        switch self {
        case .settings: "gearshape"
        case .look: "person.crop.circle"
        case .tabs: "square.on.square"
        case .bookmarks: "star"
        case .start: "square.grid.2x2"
        case .history: "clock"
        case .passwords: "key"
        case .siteData: "globe"
        case .ssh: "terminal"
        case .sql: "cylinder.split.1x2"
        case .chats: "sparkles"
        case .images: "photo"
        case .claude, .wiro: "key.horizontal"
        }
    }

    /// Dışa aktarırken Touch ID sorulur.
    var isSecret: Bool { [.passwords, .siteData, .ssh, .sql, .claude, .wiro].contains(self) }

    /// Profil klasöründeki karşılıkları; geri yüklerken eskileri bunlarla değişir.
    var files: [String] {
        switch self {
        case .settings, .claude, .wiro: []
        case .look: ["ikonlar"]
        case .tabs: ["oturum.json", "pencereler"]
        case .bookmarks: ["yer-isaretleri.json", "favoriler.json"]
        case .start: ["yeni-sekme.json"]
        case .history: ["gecmis.sqlite", "gecmis.sqlite-wal", "gecmis.sqlite-shm", "indirmeler.json"]
        case .passwords: ["sifreler.json"]
        case .siteData: ["yakinlastirma.json"]
        case .ssh: ["ssh.json"]
        case .sql: ["sql.json"]
        case .chats: ["sohbetler"]
        case .images: ["gorseller"]
        }
    }
}

/// Bir profilin (ya da profil yoksa bütün profillerin ortak) bir bölümü.
struct BackupItem: Codable, Hashable {
    var profile: Profile.ID?
    var kind: BackupKind

    var path: String { (profile.map { "profil/\($0.uuidString)/" } ?? "ortak/") + kind.rawValue }
}

struct BackupIndex: Codable {
    struct Entry: Codable, Identifiable {
        var item: BackupItem
        /// "12 sekme", "3 sunucu"
        var detail: String
        var id: BackupItem { item }
    }

    static let current = 1
    var version = current
    var app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    var date = Date.now
    var profiles: [Profile]
    var entries: [Entry]

    static func decode(_ data: Data) throws -> BackupIndex {
        struct Version: Codable { let version: Int }
        guard let v = try? JSONDecoder().decode(Version.self, from: data) else { throw BackupProblem.damaged }
        // Yeni sürümün bilmediğimiz bölümleri sessizce kaybolmasın.
        guard v.version <= current else { throw BackupProblem.tooNew }
        guard let index = try? JSONDecoder().decode(BackupIndex.self, from: data) else { throw BackupProblem.damaged }
        return index
    }
}

/// Şifrelerin yedekteki açık hâli; yalnızca şifreli yedeğin içinde ve bellekte bulunur.
struct PasswordBackup: Codable, Equatable {
    struct Item: Codable, Equatable {
        var site: String, user: String, password: String, changed: Date
    }
    var items: [Item] = []
    var never: Set<String> = []
}

struct SSHBackup: Codable, Equatable {
    /// `secret` alanı boştur; şifreler kimliğe göre ayrı durur.
    var servers: [SSHServer] = []
    var secrets: [UUID: String] = [:]
}

/// Çerezler. `HTTPCookie` doğrudan kodlanamadığı için alanları property list olarak yazılır.
enum CookieBackup {
    static func write(_ cookies: [HTTPCookie]) throws -> Data {
        let list = cookies.compactMap { $0.properties.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) } }
        return try PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
    }

    static func read(_ data: Data) throws -> [HTTPCookie] {
        guard let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { throw BackupProblem.damaged }
        return list.compactMap { HTTPCookie(properties: Dictionary(uniqueKeysWithValues: $0.map { (HTTPCookiePropertyKey($0), $1) })) }
            .filter { $0.expiresDate.map { $0 > .now } ?? true }
    }
}

/// Açık olabilen geçmiş dosyasını bozmadan okur.
nonisolated enum HistoryFile {
    private static func open<T>(_ file: URL, _ work: (OpaquePointer) -> T?) -> T? {
        var db: OpaquePointer?
        defer { sqlite3_close_v2(db) }
        guard FileManager.default.fileExists(atPath: file.path), sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else { return nil }
        sqlite3_busy_timeout(db, 3000)
        return work(db)
    }

    static func count(_ file: URL) -> Int {
        open(file) { db in
            var s: OpaquePointer?
            defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db, "SELECT count(*) FROM visits", -1, &s, nil) == SQLITE_OK, sqlite3_step(s) == SQLITE_ROW else { return nil }
            return Int(sqlite3_column_int64(s, 0))
        } ?? 0
    }

    /// Henüz ana dosyaya geçmemiş kayıtlar dahil tutarlı bir kopya.
    @concurrent static func copy(_ file: URL, to target: URL) async throws {
        let ok = open(file) { db -> Bool in
            var s: OpaquePointer?
            defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db, "VACUUM INTO ?", -1, &s, nil) == SQLITE_OK else { return false }
            sqlite3_bind_text(s, 1, target.path, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            return sqlite3_step(s) == SQLITE_DONE
        }
        guard ok == true else { throw BackupProblem.failed("Geçmiş kopyalanamadı.") }
    }
}

// MARK: Dışa aktarma

extension ProfileManager {
    /// Yedeklenebilecek her şey. Boş bölümler listede yer almaz.
    func backupEntries() async -> [BackupIndex.Entry] {
        var out = [BackupIndex.Entry(item: .init(kind: .settings), detail: "")]
        func add(_ profile: Profile.ID?, _ kind: BackupKind, _ detail: String?) {
            if let detail { out.append(.init(item: .init(profile: profile, kind: kind), detail: detail)) }
        }
        func count(_ n: Int, _ what: String) -> String? { n > 0 ? "\(n.formatted()) \(what)" : nil }

        await claude.load(for: nil)
        await wiro.load(for: nil)
        add(nil, .claude, claude.ownKey(for: nil).map(ClaudeAccount.masked))
        add(nil, .wiro, wiro.ownKeys(for: nil).map(WiroAccount.masked))
        for p in profiles {
            flushSessions(of: p.id)
            let dir = folder(p.id)
            func names(_ folder: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: dir.appending(path: folder).path)) ?? [] }
            func has(_ kind: BackupKind) -> Bool { kind.files.contains { FileManager.default.fileExists(atPath: dir.appending(path: $0).path) } }
            func links(_ name: String) -> Int { (JSONFile<[Bookmark]>(url: dir.appending(path: name)).load() ?? []).reduce(0) { $0 + $1.linkCount } }

            add(p.id, .look, "")
            add(p.id, .tabs, count(savedTabs(of: p.id)?.tabs.count ?? 0, "sekme"))
            add(p.id, .bookmarks, count(links("yer-isaretleri.json") + links("favoriler.json"), "adres"))
            add(p.id, .start, has(.start) ? "" : nil)
            let visits = HistoryFile.count(dir.appending(path: "gecmis.sqlite"))
            add(p.id, .history, count(visits, "kayıt") ?? (FileManager.default.fileExists(atPath: dir.appending(path: "indirmeler.json").path) ? "" : nil))
            add(p.id, .passwords, count(PasswordStore(file: dir.appending(path: "sifreler.json"), lock: passwordLock).items.count, "şifre"))
            add(p.id, .siteData, count(await siteStore(p.id).httpCookieStore.allCookies().count, "çerez") ?? (has(.siteData) ? "" : nil))
            add(p.id, .ssh, count(SSHStore(file: dir.appending(path: "ssh.json"), lock: passwordLock).items.count, "sunucu"))
            add(p.id, .sql, count(SQLStore(file: dir.appending(path: "sql.json"), lock: passwordLock).items.count, "sunucu"))
            add(p.id, .chats, count(names("sohbetler").count { $0.hasSuffix(".json") }, "sohbet"))
            add(p.id, .images, count(names("gorseller").count { $0.contains("-sonuc") }, "görsel"))
            await claude.load(for: p.id)
            await wiro.load(for: p.id)
            add(p.id, .claude, claude.ownKey(for: p.id).map(ClaudeAccount.masked))
            add(p.id, .wiro, wiro.ownKeys(for: p.id).map(WiroAccount.masked))
        }
        return out
    }

    /// Seçilenleri parolayla şifrelenmiş tek dosyaya yazar. Dönen metinler kullanıcıya gösterilecek uyarılardır.
    func exportBackup(_ entries: [BackupIndex.Entry], to url: URL, password: String) async throws -> [String] {
        guard !isBackupBusy else { throw BackupProblem.busy }
        isBackupBusy = true
        defer { isBackupBusy = false }
        let items = Set(entries.map(\.item))
        if items.contains(where: \.kind.isSecret) {
            // Açık kalmış kilit yetmez: bütün şifreler tek seferde dışarı çıkıyor.
            do { try await passwordLock.confirm(reason: "kayıtlı şifrelerini ve anahtarlarını yedeklemek") } catch PasswordProblem.noChip
                where !items.contains(where: { [.passwords, .ssh, .sql].contains($0.kind) }) {}
        }
        let temporary = FileManager.default.temporaryDirectory.appending(path: "wox-yedek-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temporary) }

        var parts: [BackupFile.Part] = [], unreadable = 0
        for p in profiles where items.contains(where: { $0.profile == p.id }) { flushSessions(of: p.id) }
        for item in entries.map(\.item) {
            func add(_ name: String, _ data: Data) { parts.append(.init(path: "\(item.path)/\(name)", source: .data(data))) }
            guard let id = item.profile, let p = profile(id) else {
                switch item.kind {
                case .settings:
                    add("ayarlar.json", try JSONEncoder().encode(settings.values))
                    speed.loadResults()
                    add("hiz-testi.json", try JSONEncoder().encode(speed.results))
                case .claude: if let key = claude.ownKey(for: nil) { add("anahtar", Data(key.utf8)) }
                case .wiro: if let keys = wiro.ownKeys(for: nil) { add("anahtar", Data(keys.stored.utf8)) }
                default: break
                }
                continue
            }
            let dir = folder(id)
            switch item.kind {
            case .settings: break
            case .tabs: if let s = savedTabs(of: id) { add("oturum.json", try JSONEncoder().encode(s)) }
            case .history:
                let old = dir.appending(path: "gecmis.sqlite")
                if FileManager.default.fileExists(atPath: old.path) {
                    let copy = temporary.appending(path: "\(id.uuidString).sqlite")
                    try await HistoryFile.copy(old, to: copy)
                    parts.append(.init(path: "\(item.path)/gecmis.sqlite", source: .file(copy)))
                }
                parts += Self.parts(in: dir, ["indirmeler.json"], under: item.path)
            case .passwords:
                let (backup, bad) = try PasswordStore(file: dir.appending(path: "sifreler.json"), lock: passwordLock).backup()
                unreadable += bad
                add("sifreler", try JSONEncoder().encode(backup))
            case .ssh:
                let (backup, bad) = try SSHStore(file: dir.appending(path: "ssh.json"), lock: passwordLock).backup()
                unreadable += bad
                add("sunucular", try JSONEncoder().encode(backup))
            case .sql:
                let (backup, bad) = try SQLStore(file: dir.appending(path: "sql.json"), lock: passwordLock).backup()
                unreadable += bad
                add("veritabanlari", try JSONEncoder().encode(backup))
            case .siteData:
                let store = siteStore(id)
                add("cerezler", try CookieBackup.write(await store.httpCookieStore.allCookies()))
                add("yerel-depo", try await store.fetchData(of: [WKWebsiteDataTypeLocalStorage]))
                parts += Self.parts(in: dir, item.kind.files, under: item.path)
            case .claude: if let key = claude.ownKey(for: id) { add("anahtar", Data(key.utf8)) }
            case .wiro: if let keys = wiro.ownKeys(for: id) { add("anahtar", Data(keys.stored.utf8)) }
            case .look: parts += Self.parts(in: dir, item.kind.files + [p.photo].compactMap(\.self), under: item.path)
            case .bookmarks, .start, .chats, .images: parts += Self.parts(in: dir, item.kind.files, under: item.path)
            }
        }
        let index = BackupIndex(profiles: profiles.filter { p in items.contains { $0.profile == p.id } }, entries: entries)
        parts.insert(.init(path: BackupFile.index, source: .data(try JSONEncoder().encode(index))), at: 0)
        try await BackupFile.write(parts, to: url, password: password)
        return unreadable > 0 ? ["\(unreadable) şifre açılamadığı için yedeğe girmedi; başka bir Mac'te kaydedilmiş olabilir."] : []
    }

    /// Dosyalar ve klasörlerin içindekiler; gizli dosyalar atlanır.
    private static func parts(in dir: URL, _ names: [String], under path: String) -> [BackupFile.Part] {
        let fm = FileManager.default
        return names.flatMap { name -> [BackupFile.Part] in
            let url = dir.appending(path: name)
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isFolder) else { return [] }
            guard isFolder.boolValue else { return [.init(path: "\(path)/\(name)", source: .file(url))] }
            return ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
                .map { .init(path: "\(path)/\(name)/\($0.lastPathComponent)", source: .file($0)) }
        }
    }
}

// MARK: İçe aktarma

/// Yedekteki bir profilin nereye yükleneceği.
enum BackupTarget: Hashable {
    case new, existing(Profile.ID)
}

extension ProfileManager {
    func readBackup(_ url: URL, password: String) async throws -> BackupIndex {
        try BackupIndex.decode(await BackupFile.readIndex(url, password: password))
    }

    /// Aynı profil bu Mac'te varsa onun yerine, yoksa yeni profil olarak yüklenir.
    func defaultTarget(of p: Profile) -> BackupTarget { profiles.contains { $0.id == p.id } ? .existing(p.id) : .new }

    /// Seçilenleri geri yükler. Önce hepsi açılıp hazırlanır; dosya bozuksa hiçbir şeye dokunulmaz.
    /// Yerine geçilen eski dosyalar Çöp Sepeti'ne gider. Dönen metinler kullanıcıya gösterilecek uyarılardır.
    func importBackup(_ url: URL, password: String, index: BackupIndex, items: Set<BackupItem>, targets: [Profile.ID: BackupTarget]) async throws -> [String] {
        guard !isBackupBusy else { throw BackupProblem.busy }
        isBackupBusy = true
        defer { isBackupBusy = false }
        let fm = FileManager.default
        // Aynı diskte olsun: yerine koymak yalnızca ad değiştirmek olur.
        let staging = root.appending(path: "geri-yukleme-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }

        let wanted = items.map { $0.path + "/" }
        let secret = items.filter { $0.kind.isSecret || $0.profile == nil }.map { $0.path + "/" }
        let kept = try await BackupFile.extract(url, password: password, to: staging) { path in wanted.contains { path.hasPrefix($0) } }
            inMemory: { path in !path.hasSuffix("/yakinlastirma.json") && secret.contains { path.hasPrefix($0) } }
        func read<T: Decodable>(_ type: T.Type, _ path: String) throws -> T? {
            guard let data = kept[path] else { return nil }
            guard let value = try? JSONDecoder().decode(type, from: data) else { throw BackupProblem.damaged }
            return value
        }

        // Hazırlık: bozuk ya da bu Mac'te saklanamayan bir şey varsa burada durur.
        let shared = BackupItem(kind: .settings).path
        let newSettings = try read(Preferences.self, shared + "/ayarlar.json")
        let speeds = try read([SpeedResult].self, shared + "/hiz-testi.json")
        var cookies: [Profile.ID: [HTTPCookie]] = [:]
        let sources = index.profiles.filter { p in items.contains { $0.profile == p.id } }
        for p in sources {
            func path(_ kind: BackupKind) -> String { BackupItem(profile: p.id, kind: kind).path }
            func staged(_ kind: BackupKind, _ name: String) throws -> URL {
                let dir = staging.appending(path: path(kind))
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                return dir.appending(path: name)
            }
            if let b = try read(PasswordBackup.self, path(.passwords) + "/sifreler") {
                try PasswordStore(file: staged(.passwords, "sifreler.json"), lock: passwordLock).restore(b)
            }
            if let b = try read(SSHBackup.self, path(.ssh) + "/sunucular") {
                try SSHStore(file: staged(.ssh, "ssh.json"), lock: passwordLock).restore(b)
            }
            if let b = try read(SQLBackup.self, path(.sql) + "/veritabanlari") {
                try SQLStore(file: staged(.sql, "sql.json"), lock: passwordLock).restore(b)
            }
            if let data = kept[path(.siteData) + "/cerezler"] { cookies[p.id] = try CookieBackup.read(data) }
        }

        // Değişiklik. Dosyalar yer değiştirirken araya başka iş girmez.
        var warnings: [String] = [], reopening: [Profile.ID] = [], ids: [Profile.ID: Profile.ID] = [:]
        let old = staging.appending(path: "WoxBrowser eski veriler \(Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted)))")
        for p in sources {
            let id: Profile.ID
            if case .existing(let t)? = targets[p.id], profile(t) != nil { id = t } else { id = addRestored(p) }
            ids[p.id] = id
            let kinds = BackupKind.allCases.filter { items.contains(.init(profile: p.id, kind: $0)) }
            if closeForRestore(id, keepingWindows: !kinds.contains(.tabs)) { reopening.append(id) }
            for kind in kinds {
                let from = staging.appending(path: BackupItem(profile: p.id, kind: kind).path)
                do {
                    try swap(kind.files, from: from, into: folder(id), old: old.appending(path: id.uuidString))
                    if kind == .look { try restoreLook(p, from: from, to: id) }
                } catch { warnings.append("\(p.name) › \(kind.name): \(error.localizedDescription)") }
            }
        }
        if fm.fileExists(atPath: old.path) {
            do { try fm.trashItem(at: old, resultingItemURL: nil) } catch {
                // Çöp Sepeti olmayan disklerde silinmesin, kenarda dursun.
                try? fm.moveItem(at: old, to: root.appending(path: old.lastPathComponent))
            }
        }

        for p in sources {
            guard let id = ids[p.id] else { continue }
            func note(_ kind: BackupKind, _ error: Error) { warnings.append("\(p.name) › \(kind.name): \(error.localizedDescription)") }
            if let list = cookies[p.id] { for c in list { await siteStore(id).httpCookieStore.setCookie(c) } }
            if let data = kept[BackupItem(profile: p.id, kind: .siteData).path + "/yerel-depo"], !data.isEmpty {
                do { try await siteStore(id).restoreData(data) } catch { note(.siteData, error) }
            }
            for kind in [BackupKind.claude, .wiro] {
                guard let data = kept[BackupItem(profile: p.id, kind: kind).path + "/anahtar"] else { continue }
                do { try await saveKey(data, kind, for: id) } catch { note(kind, error) }
            }
        }
        for kind in [BackupKind.claude, .wiro] {
            guard let data = kept[BackupItem(kind: kind).path + "/anahtar"] else { continue }
            do { try await saveKey(data, kind, for: nil) } catch { warnings.append("\(kind.name): \(error.localizedDescription)") }
        }
        if let newSettings { settings.values = newSettings }
        if let speeds { speed.replaceResults(speeds) }
        reopen(reopening)
        return warnings
    }

    private func saveKey(_ data: Data, _ kind: BackupKind, for id: Profile.ID?) async throws {
        let text = String(decoding: data, as: UTF8.self)
        if kind == .claude { return try await claude.save(text, for: id) }
        guard let keys = WiroKeys(stored: text) else { throw BackupProblem.damaged }
        try await wiro.save(keys, for: id)
    }

    /// Eskileri kenara alıp yenilerini koyar; yenisi konamazsa eskisini geri getirir.
    private func swap(_ names: [String], from: URL, into dir: URL, old: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        var moved: [String] = [], placed: [String] = []
        do {
            for name in names where fm.fileExists(atPath: dir.appending(path: name).path) {
                try fm.moveItem(at: dir.appending(path: name), to: old.appending(path: name))
                moved.append(name)
            }
            for name in names where fm.fileExists(atPath: from.appending(path: name).path) {
                try fm.moveItem(at: from.appending(path: name), to: dir.appending(path: name))
                placed.append(name)
            }
        } catch {
            placed.forEach { try? fm.removeItem(at: dir.appending(path: $0)) }
            moved.forEach { try? fm.moveItem(at: old.appending(path: $0), to: dir.appending(path: $0)) }
            throw error
        }
    }

    private func restoreLook(_ p: Profile, from: URL, to id: Profile.ID) throws {
        guard var now = profile(id) else { return }
        now.name = p.name
        now.colorHex = p.colorHex
        update(now)
        let photo = p.photo.flatMap { BackupFile.isSafe($0) && !$0.contains("/") ? try? Data(contentsOf: from.appending(path: $0)) : nil }
        setPhoto(photo, for: id)
    }
}

extension WKWebsiteDataStore {
    func fetchData(of types: Set<String>) async throws -> Data {
        try await withCheckedThrowingContinuation { c in
            fetchData(of: types) { data, error in
                if let data { c.resume(returning: data) } else { c.resume(throwing: error ?? BackupProblem.failed("Site verileri okunamadı.")) }
            }
        }
    }

    func restoreData(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            restoreData(data) { error in if let error { c.resume(throwing: error) } else { c.resume() } }
        }
    }
}
