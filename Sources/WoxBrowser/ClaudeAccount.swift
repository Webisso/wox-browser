import Foundation
import Observation

/// Anahtarların saklandığı yer.
nonisolated protocol KeyVault: Sendable {
    func read(_ account: String) async -> String?
    /// nil siler.
    func write(_ key: String?, _ account: String) async throws
}

/// macOS Anahtar Zinciri. Sistemin `security` aracı kullanılır: anahtarlar imzasız sürümlerde böyle
/// kaydedildi, doğrudan erişim o kayıtlar ve elde derlenen kopyalar için parola sorardı.
nonisolated struct KeychainVault: KeyVault {
    private let service: String

    /// Deneme klasörleriyle (`-dataDir`) açılan kopyalar gerçek anahtara dokunmasın.
    init(root: URL, name: String = "Claude API") {
        let isMain = root.standardizedFileURL == URL.applicationSupportDirectory.appending(path: "WoxBrowser").standardizedFileURL
        service = isMain ? "WoxBrowser \(name)" : "WoxBrowser \(name) (\(root.standardizedFileURL.path.replacing(/[^A-Za-z0-9\/._-]/, with: "_")))"
    }

    func read(_ account: String) async -> String? {
        guard let r = try? await run(["find-generic-password", "-s", service, "-a", account, "-w"]), r.status == 0 else { return nil }
        let key = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    func write(_ key: String?, _ account: String) async throws {
        if let key {
            guard key.wholeMatch(of: /[A-Za-z0-9_\-.+\/=:]{8,700}/) != nil else { throw ClaudeError(.key, "Anahtarda beklenmeyen karakterler var.") }
            // Anahtar komut satırında değil girdide gider; çalışan işlemler listesinde görünmez.
            _ = try await run(["-i"], input: "add-generic-password -U -s \"\(service)\" -a \"\(account)\" -w \"\(key)\"\n")
        } else {
            _ = try await run(["delete-generic-password", "-s", service, "-a", account])
        }
        guard await read(account) == key else { throw ClaudeError(.other, "Anahtar Zinciri'ne yazılamadı.") }
    }

    @concurrent private func run(_ arguments: [String], input: String? = nil) async throws -> (status: Int32, output: String) {
        let p = Process(), out = Pipe(), stdin = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/security")
        p.arguments = arguments
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = stdin
        try p.run()
        if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try stdin.fileHandleForWriting.close()
        let data = try out.fileHandleForReading.readToEnd() ?? Data()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// Hiçbir yere yazmayan depo; testler için.
nonisolated final class MemoryVault: KeyVault, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: String]
    init(_ keys: [String: String] = [:]) { self.keys = keys }
    func read(_ account: String) async -> String? { lock.withLock { keys[account] } }
    func write(_ key: String?, _ account: String) async throws { lock.withLock { keys[account] = key } }
}

/// Claude API anahtarları: bütün profillerin ortak anahtarı ve istenirse profile özel olanlar.
@Observable
final class ClaudeAccount {
    private static let shared = "ortak"

    private var keys: [String: String] = [:]
    private var loaded: Set<String> = []
    private var models: [String: [ClaudeModel]] = [:]
    @ObservationIgnored private let vault: KeyVault
    @ObservationIgnored let api: ClaudeAPI

    init(vault: KeyVault = MemoryVault(), api: ClaudeAPI = ClaudeAPI()) {
        self.vault = vault
        self.api = api
    }

    nonisolated static func isPlausible(_ key: String) -> Bool { key.wholeMatch(of: /[A-Za-z0-9_\-]{8,300}/) != nil }
    /// Ekranda gösterilebilecek kısaltma.
    static func masked(_ key: String) -> String { "\(key.prefix(7))…\(key.suffix(4))" }

    private func name(_ profile: Profile.ID?) -> String { profile?.uuidString ?? Self.shared }

    /// Anahtarlar açılışta değil, ilk gerektiğinde okunur.
    func load(for profile: Profile.ID?) async {
        for n in Set([Self.shared, name(profile)]) where !loaded.contains(n) {
            let key = await vault.read(n)
            if loaded.insert(n).inserted { keys[n] = key }
        }
    }

    func isLoaded(for profile: Profile.ID?) -> Bool { loaded.contains(Self.shared) && loaded.contains(name(profile)) }
    /// Yalnızca bu yere kaydedilmiş anahtar.
    func ownKey(for profile: Profile.ID?) -> String? { keys[name(profile)] }
    /// Kullanılacak anahtar: profilin kendisininki, yoksa ortak olan.
    func key(for profile: Profile.ID?) -> String? { keys[name(profile)] ?? keys[Self.shared] }

    func save(_ key: String, for profile: Profile.ID?) async throws {
        try await vault.write(key, name(profile))
        loaded.insert(name(profile))
        keys[name(profile)] = key
    }

    func remove(for profile: Profile.ID?) async {
        do { try await vault.write(nil, name(profile)) } catch { NSLog("Claude anahtarı silinemedi") }
        loaded.insert(name(profile))
        keys[name(profile)] = nil
    }

    /// Anahtarı dener; doğruysa kullanılabilen model sayısını verir.
    @discardableResult
    func test(_ key: String) async throws -> Int {
        guard Self.isPlausible(key) else { throw ClaudeError(.key, "Bu bir API anahtarına benzemiyor. Anahtar “sk-ant-” ile başlar.") }
        let list = try await api.models(key: key)
        models[key] = list
        return list.count
    }

    func loadModels(for profile: Profile.ID?) async {
        await load(for: profile)
        if let key = key(for: profile), models[key] == nil { _ = try? await test(key) }
    }

    func models(for profile: Profile.ID?) -> [ClaudeModel] {
        guard let list = key(for: profile).flatMap({ models[$0] }), !list.isEmpty else { return ClaudeModel.known }
        return list
    }
}
