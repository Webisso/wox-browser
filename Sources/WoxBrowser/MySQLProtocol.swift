import CryptoKit
import Foundation
import Security

/// Sunucunun ya da bağlantının bildirdiği sorun.
nonisolated struct SQLError: LocalizedError, Equatable, Sendable {
    /// MySQL hata numarası; bağlantı sorunlarında 0.
    var code = 0
    var message: String
    /// Bağlantı kapandı; yeniden bağlanmak gerekir.
    var isFatal = false
    /// Şifreli bağlantı kurulurken koptu; eski sunucularda şifresiz denenebilir.
    var isTLS = false

    var errorDescription: String? { code == 0 ? message : "\(message) (hata \(code))" }
    /// Sorgu istek üzerine durduruldu.
    var isInterrupted: Bool { code == 1317 }
    /// Kullanıcı adı ya da şifre kabul edilmedi.
    var isDenied: Bool { code == 1045 || code == 1698 }

    static func broken(_ text: String) -> SQLError { SQLError(message: text, isFatal: true) }
    static let garbled = broken("Sunucudan anlaşılmayan bir yanıt geldi.")
}

/// Bir hücre. Metin olmayan veriler (BLOB, BINARY) bayt olarak durur.
nonisolated enum SQLValue: Hashable, Sendable {
    case null, text(String), bytes(Data)

    var isNull: Bool { self == .null }
    /// Metin hücrelerinin yazısı; NULL ve baytlarda nil.
    var string: String? { if case .text(let s) = self { s } else { nil } }

    /// Baytlar okunabilir bir yazıysa o yazı.
    static func readable(_ data: Data) -> String? {
        guard data.count <= 4096, let s = String(data: data, encoding: .utf8), !s.unicodeScalars.contains(where: { $0.value < 32 && !"\n\r\t".unicodeScalars.contains($0) }) else { return nil }
        return s
    }

    static func hex(_ data: Data, limit: Int = .max) -> String {
        let digits = Array("0123456789ABCDEF".utf8)
        var out = [UInt8]()
        out.reserveCapacity(min(data.count, limit) * 2)
        for b in data.prefix(limit) { out.append(digits[Int(b >> 4)]); out.append(digits[Int(b & 15)]) }
        return String(decoding: out, as: UTF8.self)
    }
}

/// Sonuçtaki bir sütunun sunucudan gelen tanımı.
nonisolated struct SQLColumn: Hashable, Sendable {
    var name = ""
    /// Takma ad verilmişse tablodaki asıl ad.
    var original = ""
    var table = "", schema = ""
    var type: UInt8 = 253
    var flags: UInt16 = 0
    var charset: UInt16 = 45
    var length: UInt32 = 0

    static let bit: UInt8 = 16, json: UInt8 = 245, geometry: UInt8 = 255

    var isNumeric: Bool { [0, 1, 2, 3, 4, 5, 8, 9, 13, 16, 246].contains(type) }
    var isTemporal: Bool { [7, 10, 11, 12].contains(type) }
    /// Metne çevrilmeyen veri.
    var isBinary: Bool { type == Self.geometry || (charset == 63 && [15, 249, 250, 251, 252, 253, 254].contains(type)) }
    var isPrimaryKey: Bool { flags & 2 != 0 }
    var isUnsigned: Bool { flags & 32 != 0 }

    var typeName: String {
        let u = isUnsigned ? " unsigned" : ""
        return switch type {
        case 0, 246: "decimal" + u
        case 1: "tinyint" + u
        case 2: "smallint" + u
        case 3: "int" + u
        case 4: "float"
        case 5: "double"
        case 7: "timestamp"
        case 8: "bigint" + u
        case 9: "mediumint" + u
        case 10: "date"
        case 11: "time"
        case 12: "datetime"
        case 13: "year"
        case 16: "bit"
        case 245: "json"
        case 255: "geometry"
        case 249, 250, 251, 252: isBinary ? "blob" : "text"
        case 254 where flags & 256 != 0: "enum"
        case 254 where flags & 2048 != 0: "set"
        case 254: isBinary ? "binary" : "char"
        default: isBinary ? "varbinary" : "varchar"
        }
    }
}

/// Bir ifadenin sonucu: satırlar ya da etkilenen satır sayısı.
nonisolated struct SQLResult: Sendable {
    var columns: [SQLColumn] = []
    var rows: [[SQLValue]] = []
    var affected: UInt64 = 0
    var insertID: UInt64 = 0
    var warnings = 0
    /// Sunucunun ek açıklaması ("Rows matched: 1  Changed: 0" gibi).
    var info = ""
    /// Satır sınırı aşıldı; kalan satırlar alınmadı.
    var isTruncated = false

    var hasRows: Bool { !columns.isEmpty }
    func index(_ name: String) -> Int? { columns.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
    /// Adı verilen sütunun her satırdaki yazısı.
    func strings(_ name: String) -> [String?] {
        guard let i = index(name) else { return [] }
        return rows.map { Self.string($0[i]) }
    }
    static func string(_ v: SQLValue) -> String? {
        switch v {
        case .null: nil
        case .text(let s): s
        case .bytes(let d): String(decoding: d, as: UTF8.self)
        }
    }
    /// İlk satırın ilk hücresi.
    var first: String? { rows.first?.first.flatMap(Self.string) }
}

nonisolated enum MySQLFlag {
    static let longPassword: UInt32 = 1, longFlag: UInt32 = 4, connectWithDB: UInt32 = 8, protocol41: UInt32 = 0x200, ssl: UInt32 = 0x800,
               transactions: UInt32 = 0x2000, secureConnection: UInt32 = 0x8000, multiResults: UInt32 = 0x20000, pluginAuth: UInt32 = 0x80000,
               pluginAuthLenenc: UInt32 = 0x20_0000
    /// Sunucu durumu: ters bölü kaçış işareti değil.
    static let noBackslash: UInt16 = 0x200, moreResults: UInt16 = 8, inTransaction: UInt16 = 1
}

/// Bir paketin içini sırayla okur.
nonisolated struct PacketReader {
    let bytes: [UInt8]
    private(set) var at: Int

    init(_ bytes: [UInt8], at: Int = 0) {
        self.bytes = bytes
        self.at = at
    }

    var isAtEnd: Bool { at >= bytes.count }

    mutating func int(_ n: Int) throws -> UInt64 {
        guard n >= 0, at + n <= bytes.count else { throw SQLError.garbled }
        var v: UInt64 = 0
        for i in 0..<n { v |= UInt64(bytes[at + i]) << (8 * UInt64(i)) }
        at += n
        return v
    }

    /// Uzunluğu başında yazan sayı; NULL işaretinde (0xFB) nil.
    mutating func lenenc() throws -> UInt64? {
        let b = try int(1)
        return switch b {
        case 0xFB: nil
        case 0xFC: try int(2)
        case 0xFD: try int(3)
        case 0xFE: try int(8)
        default: b
        }
    }

    mutating func slice(_ n: Int) throws -> ArraySlice<UInt8> {
        guard n >= 0, at + n <= bytes.count else { throw SQLError.garbled }
        defer { at += n }
        return bytes[at..<(at + n)]
    }

    mutating func lenencSlice() throws -> ArraySlice<UInt8>? {
        guard let n = try lenenc() else { return nil }
        guard n <= UInt64(bytes.count) else { throw SQLError.garbled }
        return try slice(Int(n))
    }

    mutating func string() throws -> String { String(decoding: try lenencSlice() ?? [], as: UTF8.self) }

    /// Sıfır baytına kadar; sıfır yoksa sonuna kadar.
    mutating func nul() -> ArraySlice<UInt8> {
        let end = bytes[at...].firstIndex(of: 0) ?? bytes.count
        defer { at = min(end + 1, bytes.count) }
        return bytes[at..<end]
    }

    mutating func rest() -> ArraySlice<UInt8> {
        defer { at = bytes.count }
        return bytes[min(at, bytes.count)...]
    }
}

nonisolated extension [UInt8] {
    mutating func put(_ value: UInt64, bytes: Int) {
        for i in 0..<bytes { append(UInt8(truncatingIfNeeded: value >> (8 * UInt64(i)))) }
    }

    mutating func putLenenc(_ value: UInt64) {
        switch value {
        case ..<251: append(UInt8(value))
        case ..<0x1_0000: append(0xFC); put(value, bytes: 2)
        case ..<0x100_0000: append(0xFD); put(value, bytes: 3)
        default: append(0xFE); put(value, bytes: 8)
        }
    }

    mutating func putNul(_ text: String) {
        append(contentsOf: text.utf8.filter { $0 != 0 })
        append(0)
    }
}

/// Bağlanınca sunucunun gönderdiği ilk paket.
nonisolated struct MySQLGreeting: Sendable, Equatable {
    var version = ""
    var threadID: UInt32 = 0
    var capabilities: UInt32 = 0
    var scramble: [UInt8] = []
    var plugin = ""

    var isMariaDB: Bool { version.lowercased().contains("mariadb") }
    /// "MySQL 8.0.36", "MariaDB 10.11.6"
    var product: String {
        if isMariaDB {
            // "5.5.5-10.11.6-MariaDB-log": baştaki 5.5.5 eski istemciler içindir.
            let parts = version.split(separator: "-").map(String.init).filter { $0.first?.isNumber == true }
            return "MariaDB " + (parts.last ?? version)
        }
        return "MySQL " + (version.split(separator: "-").first.map(String.init) ?? version)
    }

    init() {}

    init(_ payload: [UInt8]) throws {
        var r = PacketReader(payload)
        let kind = try r.int(1)
        if kind == 0xFF {
            // Sunucu daha selam vermeden reddetti (çok bağlantı, engelli adres).
            let code = Int(try r.int(2))
            throw SQLError(code: code, message: String(decoding: r.rest(), as: UTF8.self), isFatal: true)
        }
        guard kind == 10 else { throw SQLError.broken("Bu sunucunun protokolü desteklenmiyor. MySQL ya da MariaDB sunucusu olduğundan emin ol.") }
        version = String(decoding: r.nul(), as: UTF8.self)
        threadID = UInt32(try r.int(4))
        scramble = Array(try r.slice(8))
        _ = try r.int(1)
        capabilities = UInt32(try r.int(2))
        guard !r.isAtEnd else { return }
        _ = try r.int(1)        // karakter kümesi
        _ = try r.int(2)        // durum
        capabilities |= UInt32(try r.int(2)) << 16
        let length = Int(try r.int(1))
        _ = try r.slice(10)
        if capabilities & MySQLFlag.secureConnection != 0 {
            var rest = Array(try r.slice(max(13, length - 8)))
            if rest.last == 0 { rest.removeLast() }
            scramble += rest
        }
        if capabilities & MySQLFlag.pluginAuth != 0 { plugin = String(decoding: r.nul(), as: UTF8.self) }
    }

    /// Bizim kullandığımız, sunucunun da desteklediği özellikler.
    func flags(database: String, tls: Bool) -> UInt32 {
        var f = MySQLFlag.longPassword | MySQLFlag.longFlag | MySQLFlag.protocol41 | MySQLFlag.transactions | MySQLFlag.secureConnection
            | MySQLFlag.multiResults | MySQLFlag.pluginAuth | MySQLFlag.pluginAuthLenenc
        if !database.isEmpty { f |= MySQLFlag.connectWithDB }
        if tls { f |= MySQLFlag.ssl }
        return f & (capabilities | MySQLFlag.protocol41 | MySQLFlag.longPassword)
    }

    /// utf8mb4_general_ci: MySQL ve MariaDB'nin bütün sürümlerinde var.
    static let charset: UInt8 = 45

    private static func opening(_ flags: UInt32) -> [UInt8] {
        var p = [UInt8]()
        p.put(UInt64(flags), bytes: 4)
        p.put(0x4000_0000, bytes: 4)
        p.append(charset)
        p += [UInt8](repeating: 0, count: 23)
        return p
    }

    /// Şifrelemeye geçme isteği; ardından TLS başlar.
    static func sslRequest(flags: UInt32) -> [UInt8] { opening(flags) }

    static func response(flags: UInt32, user: String, token: [UInt8], database: String, plugin: String) -> [UInt8] {
        var p = opening(flags)
        p.putNul(user)
        if flags & MySQLFlag.pluginAuthLenenc != 0 { p.putLenenc(UInt64(token.count)) } else { p.append(UInt8(min(token.count, 255))) }
        p += token
        if flags & MySQLFlag.connectWithDB != 0 { p.putNul(database) }
        if flags & MySQLFlag.pluginAuth != 0 { p.putNul(plugin) }
        return p
    }
}

/// Şifrenin sunucuya gönderilen, geri çevrilemeyen özetleri.
nonisolated enum MySQLAuth {
    static let native = "mysql_native_password", sha2 = "caching_sha2_password", sha256 = "sha256_password", clear = "mysql_clear_password"

    static func native(_ password: String, _ scramble: [UInt8]) -> [UInt8] {
        guard !password.isEmpty else { return [] }
        let one = Data(Insecure.SHA1.hash(data: Data(password.utf8)))
        let two = Data(Insecure.SHA1.hash(data: one))
        return zip(one, Insecure.SHA1.hash(data: Data(scramble.prefix(20)) + two)).map { $0 ^ $1 }
    }

    static func sha2(_ password: String, _ scramble: [UInt8]) -> [UInt8] {
        guard !password.isEmpty else { return [] }
        let one = Data(SHA256.hash(data: Data(password.utf8)))
        let two = Data(SHA256.hash(data: one))
        return zip(one, SHA256.hash(data: two + Data(scramble.prefix(20)))).map { $0 ^ $1 }
    }

    /// Şifresiz bağlantıda şifre, sunucunun açık anahtarıyla (RSA-OAEP) kapatılıp gönderilir.
    static func sealed(_ password: String, _ scramble: [UInt8], pem: String) throws -> [UInt8] {
        let failed = SQLError.broken("Sunucunun anahtarı okunamadı; şifre güvenle gönderilemedi. Bağlantıda TLS'i açmayı dene.")
        let body = pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: body), !scramble.isEmpty else { throw failed }
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let key = SecKeyCreateWithData(der as CFData, attributes, nil) ?? bare(der).flatMap({ SecKeyCreateWithData($0 as CFData, attributes, nil) }) else { throw failed }
        let plain = Array(password.utf8) + [0]
        let mixed = Data(plain.enumerated().map { $1 ^ scramble[$0 % scramble.count] })
        guard let out = SecKeyCreateEncryptedData(key, .rsaEncryptionOAEPSHA1, mixed as CFData, nil) else { throw failed }
        return Array(out as Data)
    }

    /// "SubjectPublicKeyInfo" sarmalının içindeki yalın RSA anahtarı.
    static func bare(_ der: Data) -> Data? {
        let b = Array(der)
        var at = 0
        /// Etiketi ve uzunluğu okur; içeriğin aralığını verir.
        func element(_ tag: UInt8) -> Range<Int>? {
            guard at + 2 <= b.count, b[at] == tag else { return nil }
            var n = Int(b[at + 1])
            at += 2
            if n & 0x80 != 0 {
                let count = n & 0x7F
                guard count <= 4, at + count <= b.count else { return nil }
                n = b[at..<(at + count)].reduce(0) { $0 << 8 | Int($1) }
                at += count
            }
            guard at + n <= b.count else { return nil }
            return at..<(at + n)
        }
        guard element(0x30) != nil, let algorithm = element(0x30) else { return nil }
        at = algorithm.upperBound
        guard let bits = element(0x03), bits.count > 1 else { return nil }
        return Data(b[(bits.lowerBound + 1)..<bits.upperBound])
    }
}

nonisolated enum MySQLPacket {
    /// Hata paketi (0xFF).
    static func error(_ payload: [UInt8]) -> SQLError {
        var r = PacketReader(payload, at: 1)
        let code = Int((try? r.int(2)) ?? 0)
        var text = Array(r.rest())
        if text.first == UInt8(ascii: "#"), text.count >= 6 { text.removeFirst(6) }
        return SQLError(code: code, message: String(decoding: text, as: UTF8.self))
    }

    static func column(_ payload: [UInt8]) throws -> SQLColumn {
        var r = PacketReader(payload), c = SQLColumn()
        _ = try r.lenencSlice()
        c.schema = try r.string()
        c.table = try r.string()
        _ = try r.lenencSlice()
        c.name = try r.string()
        c.original = try r.string()
        _ = try r.lenenc()
        c.charset = UInt16(try r.int(2))
        c.length = UInt32(try r.int(4))
        c.type = UInt8(try r.int(1))
        c.flags = UInt16(try r.int(2))
        return c
    }

    static func row(_ payload: [UInt8], _ columns: [SQLColumn], binary: [Bool]) throws -> [SQLValue] {
        var r = PacketReader(payload)
        var out = [SQLValue]()
        out.reserveCapacity(columns.count)
        for i in columns.indices {
            guard let cell = try r.lenencSlice() else { out.append(.null); continue }
            if columns[i].type == SQLColumn.bit {
                out.append(.text(cell.count <= 8 ? String(cell.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }) : "0x" + SQLValue.hex(Data(cell))))
            } else if binary[i] { out.append(.bytes(Data(cell))) } else { out.append(.text(String(decoding: cell, as: UTF8.self))) }
        }
        return out
    }
}
