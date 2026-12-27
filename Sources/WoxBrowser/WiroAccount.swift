import Foundation
import Observation

/// Wiro anahtarları: bütün profillerin ortak anahtarı ve istenirse profile özel olanlar.
@Observable
final class WiroAccount {
    private static let shared = "ortak"

    private var keys: [String: WiroKeys] = [:]
    private var loaded: Set<String> = []
    /// Bu açılışta okunan güncel fiyatlar.
    private var prices: [String: ImagePrice] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private let vault: KeyVault
    @ObservationIgnored let api: WiroAPI

    init(vault: KeyVault = MemoryVault(), api: WiroAPI = WiroAPI()) {
        self.vault = vault
        self.api = api
    }

    static func masked(_ k: WiroKeys) -> String { "\(k.key.prefix(4))…\(k.key.suffix(4))" }

    private func name(_ profile: Profile.ID?) -> String { profile?.uuidString ?? Self.shared }

    /// Anahtarlar açılışta değil, ilk gerektiğinde okunur.
    func load(for profile: Profile.ID?) async {
        for n in Set([Self.shared, name(profile)]) where !loaded.contains(n) {
            let saved = await vault.read(n).flatMap { WiroKeys(stored: $0) }
            if loaded.insert(n).inserted { keys[n] = saved }
        }
    }

    func isLoaded(for profile: Profile.ID?) -> Bool { loaded.contains(Self.shared) && loaded.contains(name(profile)) }
    /// Yalnızca bu yere kaydedilmiş anahtar.
    func ownKeys(for profile: Profile.ID?) -> WiroKeys? { keys[name(profile)] }
    /// Kullanılacak anahtar: profilin kendisininki, yoksa ortak olan.
    func keys(for profile: Profile.ID?) -> WiroKeys? { keys[name(profile)] ?? keys[Self.shared] }

    func save(_ k: WiroKeys, for profile: Profile.ID?) async throws {
        try await vault.write(k.stored, name(profile))
        loaded.insert(name(profile))
        keys[name(profile)] = k
    }

    func remove(for profile: Profile.ID?) async {
        do { try await vault.write(nil, name(profile)) } catch { NSLog("Wiro anahtarı silinemedi") }
        loaded.insert(name(profile))
        keys[name(profile)] = nil
    }

    func test(_ k: WiroKeys) async throws {
        guard k.isPlausible else { throw WiroError(.key, "Bunlar Wiro anahtarına benzemiyor. Projenin sayfasındaki değerleri olduğu gibi yapıştır.") }
        try await api.check(k)
    }

    // MARK: Fiyat

    private func priceID(_ model: ImageModel, _ profile: Profile.ID?) -> String { "\(model.id) \(keys(for: profile)?.key ?? "")" }

    /// Güncel fiyat; henüz gelmediyse bilinen liste fiyatı.
    func price(_ model: ImageModel, for profile: Profile.ID?) -> ImagePrice {
        prices[priceID(model, profile)] ?? ImagePrice(tiers: model.knownPrices)
    }

    func loadPrices(for profile: Profile.ID?) async {
        await load(for: profile)
        let k = keys(for: profile)
        for m in ImageModel.all {
            let id = priceID(m, profile)
            guard asked.insert(id).inserted else { continue }
            if let p = try? await api.price(m, keys: k) { prices[id] = p } else { asked.remove(id) }
        }
    }
}
