import Foundation
import Observation

/// Kayıtlı bir veritabanı sunucusu (MySQL ya da MariaDB).
struct SQLServer: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var host = ""
    var port = 3306
    var user = ""
    /// Bağlanınca seçilen veritabanı; boşsa hepsi listelenir.
    var database = ""
    var tls = SQLTarget.TLS.preferred
    /// Bağlantı bu SSH sunucusu üzerinden kurulur; `host` o sunucudan görünen adrestir.
    var tunnel: SSHServer.ID?
    /// Yoksa bağlanırken sorulur.
    var secret: SealedPassword?

    var displayName: String { name.isEmpty ? host : name }
    var address: String { "\(user)@\(host)" + (port == 3306 ? "" : ":\(port)") }

    /// Şifre bu adrese mühürlüdür; kayıt dosyasında adres değiştirilirse açılmaz.
    var context: Data { Data("sql\n\(host)\n\(port)\n\(user)".utf8) }

    /// Eksik ya da yanlış alan; her şey tamamsa nil.
    var problem: String? {
        if host.isEmpty { return "IP adresini ya da sunucu adını yaz." }
        if host.hasPrefix("-") || host.contains(where: { $0.isWhitespace || "@/'\"\\;&|`$()<>".contains($0) }) { return "IP adresi ya da sunucu adı geçerli değil." }
        if !(1...65535).contains(port) { return "Port 1 ile 65535 arasında olmalı." }
        if user.isEmpty { return "Kullanıcı adını yaz." }
        return nil
    }
}

/// Sonradan yeniden çalıştırmak için kaydedilen sorgu.
struct SQLQuery: Codable, Identifiable, Equatable {
    var id = UUID()
    var server: SQLServer.ID
    var name = ""
    var database = ""
    var text = ""
    var changed = Date.now
}

/// Bir profilin veritabanı sunucuları ve kayıtlı sorguları. Şifreler, site şifreleriyle aynı kilidi kullanır.
@Observable
final class SQLStore {
    struct Saved: Codable, Equatable {
        var servers: [SQLServer] = []
        var queries: [SQLQuery] = []
    }

    private(set) var saved = Saved()
    let lock: PasswordLock
    @ObservationIgnored private let file: JSONFile<Saved>?

    var items: [SQLServer] { saved.servers }

    init(file: URL? = nil, lock: PasswordLock = PasswordLock()) {
        self.lock = lock
        self.file = file.map { JSONFile(url: $0) }
        saved = self.file?.load() ?? Saved()
    }

    private func change(_ new: Saved) throws {
        if let file {
            try file.save(new)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.url.path)
        }
        saved = new
    }

    func item(_ id: SQLServer.ID) -> SQLServer? { saved.servers.first { $0.id == id } }

    /// Yenisini ekler ya da aynı kimlikteki kaydı değiştirir. Eldeki şifre başka bir adrese taşınacaksa kilidi açtırır.
    func save(_ server: SQLServer, secret: SSHStore.Secret) async throws {
        var s = server
        let old = item(server.id)
        switch secret {
        case .remove: s.secret = nil
        case .set(let text): s.secret = text.isEmpty ? nil : try lock.seal(text, context: s.context)
        case .keep:
            s.secret = nil
            if let old, let sealed = old.secret {
                if old.context == s.context { s.secret = sealed } else {
                    try await lock.open()
                    s.secret = try lock.seal(lock.reveal(sealed, context: old.context), context: s.context)
                }
            }
        }
        var new = saved
        if let i = new.servers.firstIndex(where: { $0.id == s.id }) { new.servers[i] = s } else { new.servers.append(s) }
        try change(new)
    }

    /// Sunucuyu ve ona kayıtlı sorguları siler.
    func delete(_ id: SQLServer.ID) throws {
        try change(Saved(servers: saved.servers.filter { $0.id != id }, queries: saved.queries.filter { $0.server != id }))
    }

    /// Kayıtlı şifre; yoksa nil. Gerekirse Touch ID sorar.
    func secret(of server: SQLServer) async throws -> String? {
        guard let sealed = server.secret else { return nil }
        try await lock.open()
        return try lock.reveal(sealed, context: server.context)
    }

    // MARK: Sorgular

    func queries(of server: SQLServer.ID) -> [SQLQuery] {
        saved.queries.filter { $0.server == server }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func query(_ id: SQLQuery.ID) -> SQLQuery? { saved.queries.first { $0.id == id } }

    func save(_ query: SQLQuery) throws {
        var new = saved, q = query
        q.changed = .now
        if let i = new.queries.firstIndex(where: { $0.id == q.id }) { new.queries[i] = q } else { new.queries.append(q) }
        try change(new)
    }

    func deleteQuery(_ id: SQLQuery.ID) throws {
        var new = saved
        new.queries.removeAll { $0.id == id }
        try change(new)
    }

    // MARK: Yedek

    /// Kilit açık olmalı. Açılamayan şifreler sayılır; sunucu şifresiz yedeklenir.
    func backup() throws -> (SQLBackup, unreadable: Int) {
        var b = SQLBackup(queries: saved.queries), bad = 0
        for s in saved.servers {
            var plain = s
            plain.secret = nil
            b.servers.append(plain)
            guard let sealed = s.secret else { continue }
            guard lock.isOpen else { throw PasswordProblem.cancelled }
            if let text = try? lock.reveal(sealed, context: s.context) { b.secrets[s.id] = text } else { bad += 1 }
        }
        return (b, bad)
    }

    /// Bütün kayıtların yerine yedektekileri koyar; şifreleri bu Mac'in anahtarıyla mühürler.
    func restore(_ b: SQLBackup) throws {
        try change(Saved(servers: b.servers.map { s in
            var s = s
            s.secret = try b.secrets[s.id].map { try lock.seal($0, context: s.context) }
            return s
        }, queries: b.queries))
    }
}

struct SQLBackup: Codable, Equatable {
    /// `secret` alanı boştur; şifreler kimliğe göre ayrı durur.
    var servers: [SQLServer] = []
    var secrets: [UUID: String] = [:]
    var queries: [SQLQuery] = []
}
