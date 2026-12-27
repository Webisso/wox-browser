import AppleArchive
import CryptoKit
import Foundation
import System

nonisolated enum BackupProblem: LocalizedError, Equatable {
    case notBackup, wrongPassword, damaged, tooNew, busy, failed(String)

    var errorDescription: String? {
        switch self {
        case .notBackup: "Bu dosya bir WoxBrowser yedeği değil."
        case .wrongPassword: "Parola yanlış."
        case .damaged: "Yedek dosyası bozuk ya da eksik; hiçbir şey değiştirilmedi."
        case .tooNew: "Bu yedek daha yeni bir WoxBrowser sürümüyle alınmış. Önce uygulamayı güncelle."
        case .busy: "Başka bir yedekleme işlemi sürüyor."
        case .failed(let text): text
        }
    }
}

/// Şifreli ve sıkıştırılmış tek dosya (Apple Encrypted Archive). Anahtar paroladan scrypt ile türetilir;
/// dosyanın değiştirilmiş ya da yarım kalmış hâli açılmaz.
nonisolated enum BackupFile {
    static let ending = "woxyedek"
    static let minimumPassword = 8
    static let index = "icindekiler.json"

    struct Part: Sendable {
        enum Source: Sendable { case data(Data), file(URL) }
        /// "ortak/ayarlar/ayarlar.json", "profil/<kimlik>/sohbetler/…"
        let path: String
        let source: Source
    }

    private static let block = 1 << 20
    private static var pathKey: ArchiveHeader.FieldKey { .init("PAT") }
    private static var dataKey: ArchiveHeader.FieldKey { .init("DAT") }

    /// Arşiv kısa parolaları kabul etmez; sabit uzunluktaki özeti verilir, yavaşlatmayı (scrypt) arşiv yapar.
    /// "ğ" gibi harflerin farklı kodlanışları aynı parola sayılır.
    private static func key(_ password: String) -> String {
        SHA256.hash(data: Data(password.precomposedStringWithCanonicalMapping.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Önce yanına yazar, bitince yerine koyar; yarım yedek kalmaz.
    @concurrent static func write(_ parts: [Part], to url: URL, password: String) async throws {
        let draft = url.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).yarim")
        defer { try? FileManager.default.removeItem(at: draft) }
        try encode(parts, to: draft, password: password)
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: draft)
        } else { try FileManager.default.moveItem(at: draft, to: url) }
    }

    private static func encode(_ parts: [Part], to url: URL, password: String) throws {
        let context = ArchiveEncryptionContext(profile: .hkdf_sha256_aesctr_hmac__scrypt__none, compressionAlgorithm: .lzfse)
        try context.setPassword(key(password))
        guard let file = ArchiveByteStream.fileStream(path: FilePath(url.path), mode: .writeOnly, options: [.create, .truncate],
                                                      permissions: FilePermissions(rawValue: 0o600)) else {
            throw BackupProblem.failed("Seçtiğin yere yazılamıyor.")
        }
        guard let sealed = ArchiveByteStream.encryptionStream(writingTo: file, encryptionContext: context) else {
            try? file.close()
            throw BackupProblem.failed("Yedek şifrelenemedi.")
        }
        guard let out = ArchiveStream.encodeStream(writingTo: sealed) else {
            try? sealed.close(); try? file.close()
            throw BackupProblem.failed("Yedek oluşturulamadı.")
        }
        do { for part in parts { try add(part, to: out) } } catch {
            out.cancel()
            try? out.close(); try? sealed.close(); try? file.close()
            throw error
        }
        // Son bloklar kapanırken yazılır; disk dolduysa hata burada çıkar.
        do { try out.close() } catch { try? sealed.close(); try? file.close(); throw error }
        do { try sealed.close() } catch { try? file.close(); throw error }
        try file.close()
    }

    private static func add(_ part: Part, to out: ArchiveStream) throws {
        func head(_ size: Int) throws {
            let h = ArchiveHeader()
            h.append(.uint(key: ArchiveHeader.FieldKey("TYP"), value: UInt64(UInt8(ascii: "F"))))     // düz dosya; türsüz kayıt okunamıyor
            h.append(.string(key: pathKey, value: part.path))
            h.append(.blob(key: dataKey, size: UInt64(size)))
            try out.writeHeader(h)
        }
        func write(_ data: Data) throws { try data.withUnsafeBytes { try out.writeBlob(key: dataKey, from: $0) } }
        switch part.source {
        case .data(let data):
            try head(data.count)
            if !data.isEmpty { try write(data) }
        case .file(let url):
            let f = try FileHandle(forReadingFrom: url)
            defer { try? f.close() }
            var left = Int(try f.seekToEnd())
            try f.seek(toOffset: 0)
            try head(left)
            while left > 0 {
                guard let chunk = try f.read(upToCount: min(block, left)), !chunk.isEmpty else {
                    throw BackupProblem.failed("“\(url.lastPathComponent)” okunurken değişti. Yeniden dene.")
                }
                try write(chunk)
                left -= chunk.count
            }
        }
    }

    /// Yalnızca başlıktaki içindekiler listesi; gerisi açılmaz.
    @concurrent static func readIndex(_ url: URL, password: String) async throws -> Data {
        var found: Data?
        try decode(url, password: password) { path, size, read in
            guard path == index, size < 50_000_000 else { throw BackupProblem.damaged }
            var data = Data()
            try read { data.append($0) }
            found = data
            return false
        }
        guard let found else { throw BackupProblem.damaged }
        return found
    }

    /// `wants` ile seçilen dosyaları `folder`'a çıkarır; `inMemory` olanlar diske yazılmadan döner.
    @concurrent static func extract(_ url: URL, password: String, to folder: URL, wants: @Sendable (String) -> Bool,
                                    inMemory: @Sendable (String) -> Bool) async throws -> [String: Data] {
        var kept: [String: Data] = [:]
        let fm = FileManager.default
        try decode(url, password: password) { path, _, read in
            guard isSafe(path) else { throw BackupProblem.damaged }
            guard path != index, wants(path) else { try read { _ in }; return true }
            if inMemory(path) {
                var data = Data()
                try read { data.append($0) }
                kept[path] = data
            } else {
                let target = folder.appending(path: path)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard !fm.fileExists(atPath: target.path), fm.createFile(atPath: target.path, contents: nil) else { throw BackupProblem.damaged }
                let f = try FileHandle(forWritingTo: target)
                defer { try? f.close() }
                try read { try f.write(contentsOf: $0) }
            }
            return true
        }
        return kept
    }

    /// Klasörün dışına çıkan ya da gizli ad taşıyan yol kabul edilmez.
    static func isSafe(_ path: String) -> Bool {
        !path.isEmpty && !path.contains("\0") && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
    }

    /// Her kayıt için `visit(yol, boyut, oku)`; `false` dönerse durur.
    private static func decode(_ url: URL, password: String,
                               _ visit: (String, UInt64, ((Data) throws -> Void) throws -> Void) throws -> Bool) throws {
        guard let file = ArchiveByteStream.fileStream(path: FilePath(url.path), mode: .readOnly, options: [], permissions: []) else {
            throw BackupProblem.failed("Dosya okunamadı.")
        }
        defer { try? file.close() }
        guard let context = ArchiveEncryptionContext(from: file), context.profile == .hkdf_sha256_aesctr_hmac__scrypt__none else { throw BackupProblem.notBackup }
        do { try context.setPassword(key(password)) } catch { throw BackupProblem.wrongPassword }
        guard let plain = ArchiveByteStream.decryptionStream(readingFrom: file, encryptionContext: context) else { throw BackupProblem.wrongPassword }
        defer { try? plain.close() }
        guard let archive = ArchiveStream.decodeStream(readingFrom: plain) else { throw BackupProblem.damaged }
        defer { try? archive.close() }

        /// Arşivin kendi hataları "bozuk" demektir; diske yazma hataları olduğu gibi kalır.
        func checked<T>(_ work: () throws -> T) throws -> T { do { return try work() } catch { throw BackupProblem.damaged } }
        while let header = try checked({ try archive.readHeader() }) {
            guard case .string(_, let path)? = header.field(forKey: pathKey), case .blob(_, let size, _)? = header.field(forKey: dataKey) else { throw BackupProblem.damaged }
            let goOn = try visit(path, size) { take in
                var left = size
                while left > 0 {
                    var chunk = Data(count: Int(min(UInt64(block), left)))
                    try checked { try chunk.withUnsafeMutableBytes { try archive.readBlob(key: dataKey, into: $0) } }
                    try take(chunk)
                    left -= UInt64(chunk.count)
                }
            }
            if !goOn { return }
        }
    }
}
