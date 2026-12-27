import AppKit
import CryptoKit
import LocalAuthentication
import Observation

/// Şifreleri açan anahtar. Açık yarısıyla herkes şifreleyebilir, okumak için gizli yarısı gerekir.
protocol PasswordKey {
    /// Anahtar yoksa oluşturur.
    func publicKey() throws -> P256.KeyAgreement.PublicKey
    /// Kullanıcıya sorar; dönen işlev kilitlenene kadar yeniden sormadan çözer.
    func unlock(reason: String) async throws -> PasswordOpener
}

/// (şifreli veri, birlikte doğrulanan bilgi) -> açık veri
typealias PasswordOpener = @MainActor (SealedPassword, Data) throws -> Data

struct SealedPassword: Codable, Equatable {
    let key: Data
    let text: Data

    static let suite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256
    static let info = Data("WoxBrowser şifre 1".utf8)

    init(_ plain: Data, for key: P256.KeyAgreement.PublicKey, with context: Data) throws {
        var sender = try HPKE.Sender(recipientKey: key, ciphersuite: Self.suite, info: Self.info)
        text = try sender.seal(plain, authenticating: context)
        self.key = sender.encapsulatedKey
    }
}

enum PasswordProblem: LocalizedError {
    case noChip, damagedKey, cancelled, unreadable, failed(String)

    var errorDescription: String? {
        switch self {
        case .noChip: "Bu Mac'te güvenlik çipi kullanılamıyor; şifreler güvenle saklanamadığı için kaydedilmedi."
        case .damagedKey: "Şifrelerin anahtarı okunamadı. Anahtar dosyası değişmiş ya da başka bir Mac'ten gelmiş olabilir."
        case .cancelled: "Vazgeçildi."
        case .unreadable: "Bu şifre açılamadı. Başka bir Mac'te kaydedilmiş olabilir."
        case .failed(let text): text
        }
    }
}

/// Anahtar Mac'in güvenlik çipinde oluşur ve oradan çıkamaz. Dosyada duran veri yalnızca bu çipte işe yarar;
/// kullanmak Touch ID ya da Mac parolası ister. Uygulamanın imzası değişse de geçerli kalır.
struct ChipKey: PasswordKey {
    let file: URL

    private static func access() throws -> SecAccessControl {
        guard let a = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], nil)
        else { throw PasswordProblem.noChip }
        return a
    }

    private func load(_ context: LAContext? = nil) throws -> SecureEnclave.P256.KeyAgreement.PrivateKey? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let data = try? Data(contentsOf: file),
              let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: data, authenticationContext: context)
        else { throw PasswordProblem.damagedKey }
        return key
    }

    func publicKey() throws -> P256.KeyAgreement.PublicKey {
        guard SecureEnclave.isAvailable else { throw PasswordProblem.noChip }
        if let old = try load() { return old.publicKey }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: Self.access())
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try key.dataRepresentation.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return key.publicKey
    }

    func unlock(reason: String) async throws -> PasswordOpener {
        guard SecureEnclave.isAvailable else { throw PasswordProblem.noChip }
        let context = LAContext()
        guard let key = try load(context) else { throw PasswordProblem.damagedKey }
        let access = try Self.access()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            context.evaluateAccessControl(access, operation: .useKeyKeyExchange, localizedReason: reason) { @Sendable ok, error in
                if ok { return c.resume() }
                let cancelled = [LAError.userCancel, .appCancel, .systemCancel].contains((error as? LAError)?.code)
                c.resume(throwing: cancelled ? PasswordProblem.cancelled : .failed(error?.localizedDescription ?? "Kilit açılamadı."))
            }
        }
        return { sealed, info in
            var r = try HPKE.Recipient(privateKey: key, ciphersuite: SealedPassword.suite, info: SealedPassword.info, encapsulatedKey: sealed.key)
            return try r.open(sealed.text, authenticating: info)
        }
    }
}

/// Testler için bellekte duran anahtar.
final class MemoryKey: PasswordKey {
    private let key = P256.KeyAgreement.PrivateKey()
    private(set) var asked = 0
    var refuses = false

    func publicKey() -> P256.KeyAgreement.PublicKey { key.publicKey }

    func unlock(reason: String) async throws -> PasswordOpener {
        asked += 1
        await Task.yield()
        if refuses { throw PasswordProblem.cancelled }
        return { [key] sealed, info in
            var r = try HPKE.Recipient(privateKey: key, ciphersuite: SealedPassword.suite, info: SealedPassword.info, encapsulatedKey: sealed.key)
            return try r.open(sealed.text, authenticating: info)
        }
    }
}

/// Bütün profillerin ortak kilidi: ilk gerektiğinde bir kez sorar, Mac kilitlenince ya da uyuyunca kapanır.
@Observable
final class PasswordLock {
    @ObservationIgnored private let key: PasswordKey
    @ObservationIgnored private var opener: PasswordOpener?
    @ObservationIgnored private var asking: Task<PasswordOpener, Error>?
    /// Onay beklerken kilitlenirse gelen onay geçersizdir.
    @ObservationIgnored private var round = 0
    private(set) var isOpen = false

    init(key: PasswordKey = MemoryKey()) { self.key = key }

    /// Uygulama açıkken Mac'in kilitlenmesini izler.
    func followScreen() {
        let lock: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: lock)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main, using: lock)
        }
    }

    /// Kilit açık olsa da yeniden sorar.
    func confirm(reason: String) async throws {
        _ = try key.publicKey()     // yoksa oluşur
        close()
        try await open(reason: reason)
    }

    func open(reason: String = "kayıtlı şifrelerini kullanmak") async throws {
        if isOpen { return }
        let task = asking ?? Task { [key] in try await key.unlock(reason: reason) }
        asking = task
        let started = round
        defer { if started == round { asking = nil } }
        let new = try await task.value
        guard started == round else { throw PasswordProblem.cancelled }
        opener = new
        isOpen = true
    }

    func close() {
        round += 1
        asking = nil
        opener = nil
        isOpen = false
    }

    func seal(_ password: String, context: Data) throws -> SealedPassword {
        try SealedPassword(Data(password.utf8), for: key.publicKey(), with: context)
    }

    /// Kilit açık değilse hata verir; sormaz.
    func reveal(_ sealed: SealedPassword, context: Data) throws -> String {
        guard let opener else { throw PasswordProblem.cancelled }
        guard let data = try? opener(sealed, context) else { throw PasswordProblem.unreadable }
        return String(decoding: data, as: UTF8.self)
    }
}
