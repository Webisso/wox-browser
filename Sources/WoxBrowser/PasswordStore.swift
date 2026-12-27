import AppKit
import Observation
import UniformTypeIdentifiers
import WebKit

struct SavedPassword: Codable, Identifiable, Equatable {
    var id = UUID()
    /// "ornek.com" ya da "localhost:3000".
    let site: String
    let user: String
    let secret: SealedPassword
    var changed = Date.now

    /// Şifre bu site ve kullanıcı adıyla birlikte mühürlenir; dosyada site adı değiştirilirse açılmaz.
    static func context(_ site: String, _ user: String) -> Data { Data("\(site)\n\(user)".utf8) }

    var url: URL? { URL(string: (SiteSecurity.isLocal(PasswordSite.host(site)) ? "http://" : "https://") + site) }
}

/// Şifrenin ait olduğu site. Yalnızca birebir aynı sitede önerilir; tek istisna "www." farkıdır.
enum PasswordSite {
    /// Şifresiz bağlantılarda nil; kendi bilgisayarındaki sunucular hariç.
    static func key(scheme: String?, host: String?, port: Int?) -> String? {
        guard let scheme = scheme?.lowercased(), var host = host?.lowercased(), !host.isEmpty else { return nil }
        guard scheme == "https" || (scheme == "http" && SiteSecurity.isLocal(host)) else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
        let usual = scheme == "https" ? 443 : 80
        return port.map { $0 == 0 || $0 == usual ? host : "\(host):\($0)" } ?? host
    }

    static func key(_ url: URL?) -> String? { key(scheme: url?.scheme, host: url?.host(), port: url?.port) }
    static func key(_ origin: WKSecurityOrigin) -> String? { key(scheme: origin.protocol, host: origin.host, port: origin.port) }

    /// Elle yazılan ya da dosyadan gelen adres.
    static func key(typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if text.contains("://") { return key(URL(string: text)) }
        guard let url = URL(string: "https://\(text)"), let host = url.host(), host.contains(".") || SiteSecurity.isLocal(host) else { return nil }
        return key(scheme: SiteSecurity.isLocal(host) ? "http" : "https", host: host, port: url.port)
    }

    static func host(_ key: String) -> String {
        key.hasPrefix("[") ? String(key.prefix { $0 != "]" }.dropFirst()) : String(key.prefix { $0 != ":" })
    }
}

/// Bir profilin şifreleri. Site ve kullanıcı adları okunur, şifreler çipteki anahtarla şifreli durur.
@Observable
final class PasswordStore {
    private struct Saved: Codable {
        var items: [SavedPassword]
        var never: Set<String>
    }

    private(set) var items: [SavedPassword] = []
    /// "Bu sitede sorma" denen siteler.
    var never: Set<String> = [] { didSet { if never != oldValue { try? save() } } }
    let lock: PasswordLock
    @ObservationIgnored private let file: JSONFile<Saved>?

    init(file: URL? = nil, lock: PasswordLock = PasswordLock()) {
        self.lock = lock
        self.file = file.map { JSONFile(url: $0) }
        if let saved = self.file?.load() {
            items = saved.items
            never = saved.never
        }
    }

    private func save() throws {
        guard let file else { return }
        try file.save(Saved(items: items, never: never))
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.url.path)
    }

    /// Diske yazılamazsa bellektekini de geri alır; kaydedildi sanılmasın.
    private func change(_ edit: () throws -> Void) throws {
        let old = items
        do { try edit(); try save() } catch { items = old; throw error }
    }

    func items(for site: String) -> [SavedPassword] {
        items.filter { $0.site == site }.sorted { $0.changed > $1.changed }
    }

    func item(_ site: String, _ user: String) -> SavedPassword? { items.first { $0.site == site && $0.user == user } }

    /// Aynı site ve kullanıcı varsa şifresini değiştirir. Kilidin açık olması gerekmez.
    func set(_ password: String, site: String, user: String) throws {
        let secret = try lock.seal(password, context: SavedPassword.context(site, user))
        try change {
            let old = item(site, user)
            items.removeAll { $0.id == old?.id }
            items.append(SavedPassword(id: old?.id ?? UUID(), site: site, user: user, secret: secret))
        }
    }

    /// Düzenlenen kaydın yerine yenisini koyar.
    func replace(_ old: SavedPassword, site: String, user: String, password: String) throws {
        let secret = try lock.seal(password, context: SavedPassword.context(site, user))
        try change {
            items.removeAll { $0.id == old.id || ($0.site == site && $0.user == user) }
            items.append(SavedPassword(id: old.id, site: site, user: user, secret: secret))
        }
    }

    func delete(_ ids: Set<SavedPassword.ID>) throws { try change { items.removeAll { ids.contains($0.id) } } }

    /// Kilit kapalıysa nil.
    func revealed(_ item: SavedPassword) -> String? { try? lock.reveal(item.secret, context: SavedPassword.context(item.site, item.user)) }

    /// Gerekirse Touch ID sorar.
    func password(of item: SavedPassword) async throws -> String {
        try await lock.open()
        return try lock.reveal(item.secret, context: SavedPassword.context(item.site, item.user))
    }

    /// Kilit açık olmalı. Açılamayan şifreler sayılır, geri kalanlar yedeğe girer.
    func backup() throws -> (PasswordBackup, unreadable: Int) {
        guard lock.isOpen || items.isEmpty else { throw PasswordProblem.cancelled }
        let open = items.compactMap { i in revealed(i).map { PasswordBackup.Item(site: i.site, user: i.user, password: $0, changed: i.changed) } }
        return (PasswordBackup(items: open, never: never), items.count - open.count)
    }

    /// Bütün kayıtların yerine yedektekileri koyar; şifreleri bu Mac'in anahtarıyla mühürler.
    func restore(_ b: PasswordBackup) throws {
        let new = try b.items.map {
            SavedPassword(site: $0.site, user: $0.user, secret: try lock.seal($0.password, context: SavedPassword.context($0.site, $0.user)), changed: $0.changed)
        }
        try change { items = new }
        never = b.never
    }

    struct ImportCount: Equatable { var added = 0, known = 0, skipped = 0 }

    /// Zaten kayıtlı hesapların şifresine dokunmaz.
    func add(_ rows: [PasswordCSV.Row]) throws -> ImportCount {
        var count = ImportCount(), new: [SavedPassword] = []
        var seen = Set(items.map { SavedPassword.context($0.site, $0.user) })
        for r in rows {
            guard let site = PasswordSite.key(typed: r.url), !r.password.isEmpty else { count.skipped += 1; continue }
            let context = SavedPassword.context(site, r.user)
            guard seen.insert(context).inserted else { count.known += 1; continue }
            new.append(SavedPassword(site: site, user: r.user, secret: try lock.seal(r.password, context: context)))
        }
        count.added = new.count
        if !new.isEmpty { try change { items += new } }
        return count
    }
}

/// Chrome, Safari, Firefox ve öbürlerinin dışa aktardığı şifre dosyası.
enum PasswordCSV {
    struct Row: Equatable { let url, user, password: String }

    /// Başlıkta adres ve şifre sütunu yoksa nil.
    static func parse(_ text: String) -> [Row]? {
        var table = records(text)
        guard !table.isEmpty else { return nil }
        let head = table.removeFirst().map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func column(_ names: [String]) -> Int? { names.lazy.compactMap { head.firstIndex(of: $0) }.first }
        guard let url = column(["url", "login_uri", "website", "web site"]), let password = column(["password", "login_password"]) else { return nil }
        let user = column(["username", "login_username", "user", "email"])
        return table.filter { $0 != [""] }.map { r in
            Row(url: r[safe: url] ?? "", user: user.flatMap { r[safe: $0] } ?? "", password: r[safe: password] ?? "")
        }
    }

    /// Tırnak içindeki virgül, satır sonu ve çift tırnakları korur.
    static func records(_ text: String) -> [[String]] {
        var out: [[String]] = [], row: [String] = [], field = "", quoted = false
        var it = text.unicodeScalars.makeIterator(), next = it.next()
        if next == "\u{FEFF}" { next = it.next() }
        while let c = next {
            next = it.next()
            if quoted {
                if c != "\"" { field.unicodeScalars.append(c) }
                else if next == "\"" { field += "\""; next = it.next() }
                else { quoted = false }
            } else if c == "\"", field.isEmpty { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" || c == "\r" {
                if c == "\r", next == "\n" { next = it.next() }
                out.append(row + [field]); row = []; field = ""
            } else { field.unicodeScalars.append(c) }
        }
        if !field.isEmpty || !row.isEmpty { out.append(row + [field]) }
        return out
    }
}
