import Foundation
import Observation

struct SSHServer: Codable, Identifiable, Equatable {
    enum Method: String, Codable, CaseIterable { case password, key }

    var id = UUID()
    var name = ""
    var host = ""
    var port = 22
    var user = ""
    var method = Method.password
    /// Özel anahtar dosyasının yolu; dosyanın kendisi kopyalanmaz.
    var keyPath = ""
    /// Bağlanınca kabuğa yazılır.
    var startup = ""
    /// Sunucu şifresi ya da anahtar dosyasının parolası. Yoksa bağlanırken sorulur.
    var secret: SealedPassword?

    var displayName: String { name.isEmpty ? host : name }
    var address: String { "\(user)@\(host)" + (port == 22 ? "" : ":\(port)") }

    /// Şifre bu sunucuya, parola bu dosyaya mühürlüdür; kayıt dosyasında adres değiştirilirse açılmaz.
    var context: Data {
        Data((method == .password ? "ssh\n\(host)\n\(port)\n\(user)" : "ssh-anahtar\n\(keyPath)").utf8)
    }

    /// Eksik ya da yanlış alan; her şey tamamsa nil.
    var problem: String? {
        if host.isEmpty { return "IP adresini ya da sunucu adını yaz." }
        if host.hasPrefix("-") || host.contains(where: { $0.isWhitespace || "@/'\"\\;&|`$()<>".contains($0) }) { return "IP adresi ya da sunucu adı geçerli değil." }
        if !(1...65535).contains(port) { return "Port 1 ile 65535 arasında olmalı." }
        if user.isEmpty { return "Kullanıcı adını yaz." }
        if user.hasPrefix("-") || user.contains(where: { $0.isWhitespace || "@'\"\\;&|`$()<>".contains($0) }) { return "Kullanıcı adı geçerli değil." }
        if method == .key {
            if keyPath.isEmpty { return "Özel anahtar dosyasını seç." }
            var isFolder: ObjCBool = false
            if !FileManager.default.fileExists(atPath: Self.expand(keyPath), isDirectory: &isFolder) || isFolder.boolValue { return "Anahtar dosyası bulunamadı." }
            if keyPath.lowercased().hasSuffix(".pub") { return "Bu, açık anahtar. Aynı adlı, .pub ile bitmeyen dosyayı seç." }
            if keyPath.lowercased().hasSuffix(".ppk") { return "PuTTY (.ppk) anahtarı kullanılamaz. PuTTYgen'de OpenSSH biçiminde dışa aktar." }
        }
        return nil
    }

    static func expand(_ path: String) -> String { (path as NSString).expandingTildeInPath }

    /// ssh, sahibinden başkasının okuyabildiği anahtarı kabul etmez.
    var keyIsExposed: Bool {
        guard method == .key, let mode = try? FileManager.default.attributesOfItem(atPath: Self.expand(keyPath))[.posixPermissions] as? Int else { return false }
        return mode & 0o077 != 0
    }
}

/// Bir profilin sunucuları. Şifreler, kayıtlı site şifreleriyle aynı kilidi kullanır.
@Observable
final class SSHStore {
    enum Secret: Equatable { case keep, set(String), remove }

    private(set) var items: [SSHServer] = []
    let lock: PasswordLock
    @ObservationIgnored private let file: JSONFile<[SSHServer]>?

    init(file: URL? = nil, lock: PasswordLock = PasswordLock()) {
        self.lock = lock
        self.file = file.map { JSONFile(url: $0) }
        items = self.file?.load() ?? []
    }

    private func change(_ new: [SSHServer]) throws {
        if let file {
            try file.save(new)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.url.path)
        }
        items = new
    }

    func item(_ id: SSHServer.ID) -> SSHServer? { items.first { $0.id == id } }

    /// Yenisini ekler ya da aynı kimlikteki kaydı değiştirir. Eldeki şifre başka bir adrese taşınacaksa kilidi açtırır.
    func save(_ server: SSHServer, secret: Secret) async throws {
        var s = server
        let old = item(server.id)
        switch secret {
        case .remove: s.secret = nil
        case .set(let text): s.secret = text.isEmpty ? nil : try lock.seal(text, context: s.context)
        case .keep:
            s.secret = nil
            if let old, let sealed = old.secret, old.method == s.method {
                if old.context == s.context { s.secret = sealed } else {
                    try await lock.open()
                    s.secret = try lock.seal(lock.reveal(sealed, context: old.context), context: s.context)
                }
            }
        }
        var new = items
        if let i = new.firstIndex(where: { $0.id == s.id }) { new[i] = s } else { new.append(s) }
        try change(new)
    }

    func delete(_ id: SSHServer.ID) throws { try change(items.filter { $0.id != id }) }

    /// Kayıtlı şifre; yoksa nil. Gerekirse Touch ID sorar.
    func secret(of server: SSHServer) async throws -> String? {
        guard let sealed = server.secret else { return nil }
        try await lock.open()
        return try lock.reveal(sealed, context: server.context)
    }

    /// Kilit açık olmalı. Açılamayan şifreler sayılır; sunucu şifresiz yedeklenir.
    func backup() throws -> (SSHBackup, unreadable: Int) {
        var b = SSHBackup(), bad = 0
        for s in items {
            var plain = s
            plain.secret = nil
            b.servers.append(plain)
            guard let sealed = s.secret else { continue }
            guard lock.isOpen else { throw PasswordProblem.cancelled }
            if let text = try? lock.reveal(sealed, context: s.context) { b.secrets[s.id] = text } else { bad += 1 }
        }
        return (b, bad)
    }

    /// Bütün sunucuların yerine yedektekileri koyar; şifreleri bu Mac'in anahtarıyla mühürler.
    func restore(_ b: SSHBackup) throws {
        try change(b.servers.map { s in
            var s = s
            s.secret = try b.secrets[s.id].map { try lock.seal($0, context: s.context) }
            return s
        })
    }
}
