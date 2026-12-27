import Foundation

/// Wiro'daki bir görsel modeli ve ayarları. Alanlar modelin yayımlanmış şemasındaki gibidir:
/// https://wiro.ai/models/<yol>/llms-full.txt
nonisolated struct ImageModel: Identifiable, Hashable, Sendable {
    struct Option: Identifiable, Hashable, Sendable {
        struct Choice: Hashable, Sendable { let value: String; let label: String }
        let id: String
        let title: String
        let help: String
        let standard: String
        let choices: [Choice]

        func label(_ value: String) -> String { choices.first { $0.value == value }?.label ?? value }
    }

    /// API'deki yolu: "google/nano-banana-2".
    let id: String
    let name: String
    let note: String
    /// Bir istekte gönderilebilen en çok görsel.
    let maxInputs: Int
    let options: [Option]
    /// Güncel fiyat gelene kadar kullanılan liste fiyatları (27 Aralık 2026).
    let knownPrices: [ImagePrice.Tier]

    /// Tanınmayan ya da eksik değerler modelin varsayılanına döner.
    func values(_ saved: [String: String]?) -> [String: String] {
        Dictionary(uniqueKeysWithValues: options.map { o in
            let v = saved?[o.id]
            return (o.id, v.flatMap { v in o.choices.contains { $0.value == v } ? v : nil } ?? o.standard)
        })
    }

    static func named(_ id: String) -> ImageModel { all.first { $0.id == id } ?? nanoBanana }
    static let all = [nanoBanana, seedream]

    static let nanoBanana = ImageModel(
        id: "google/nano-banana-2", name: "Nano Banana 2", note: "Google. En çok 14 görsel, 4K'ya kadar.", maxInputs: 14,
        options: [
            Option(id: "resolution", title: "Çözünürlük", help: "Fiyatı çözünürlük belirler.", standard: "1K", choices: [
                .init(value: "512", label: "512"), .init(value: "1K", label: "1K"), .init(value: "2K", label: "2K"), .init(value: "4K", label: "4K"),
            ]),
            Option(id: "aspectRatio", title: "En boy oranı", help: "Otomatik, eklenen görselin oranını korur.", standard: "",
                   choices: [.init(value: "", label: "Otomatik")] + sizes.map { .init(value: $0.ratio, label: $0.ratio) }),
            Option(id: "safetySetting", title: "Güvenlik filtresi", help: "Google'ın sakıncalı içerik filtresinin sıkılığı.", standard: "OFF", choices: [
                .init(value: "OFF", label: "Kapalı"), .init(value: "BLOCK_NONE", label: "Hiçbirini engelleme"),
                .init(value: "BLOCK_ONLY_HIGH", label: "Yalnızca yüksek risk"), .init(value: "BLOCK_MEDIUM_AND_ABOVE", label: "Orta ve üstü"),
                .init(value: "BLOCK_LOW_AND_ABOVE", label: "Düşük ve üstü"),
            ]),
        ],
        knownPrices: [.init("resolution", "512", 0.045), .init("resolution", "1K", 0.067), .init("resolution", "2K", 0.101), .init("resolution", "4K", 0.151)])

    static let seedream = ImageModel(
        id: "bytedance/seedream-5-5", name: "Seedream 5.5", note: "ByteDance. Tek görsel düzenler, saydam arka plan verebilir.", maxInputs: 1,
        options: [
            Option(id: "resolution", title: "Çözünürlük", help: "Fiyatı çözünürlük belirler.", standard: "1k", choices: [
                .init(value: "1k", label: "1K"), .init(value: "1.5k", label: "1,5K"), .init(value: "2k", label: "2K"),
            ]),
            Option(id: "aspectRatio", title: "En boy oranı", help: "Otomatik seçilirse oranı model belirler.", standard: "auto",
                   choices: [.init(value: "auto", label: "Otomatik")]
                       + ["1:1", "16:9", "9:16", "4:3", "3:4", "3:2", "2:3", "5:4", "4:5", "21:9", "9:21"].map { .init(value: $0, label: $0) }),
            Option(id: "background", title: "Arka plan", help: "Saydam arka plan PNG olarak gelir.", standard: "auto", choices: [
                .init(value: "auto", label: "Otomatik"), .init(value: "transparent", label: "Saydam"), .init(value: "opaque", label: "Dolu"),
            ]),
            Option(id: "outputFormat", title: "Dosya biçimi", help: "", standard: "jpeg", choices: [
                .init(value: "jpeg", label: "JPEG"), .init(value: "png", label: "PNG"),
            ]),
            Option(id: "watermark", title: "Filigran", help: "Sağ alt köşeye “AI generated” yazar.", standard: "false", choices: [
                .init(value: "false", label: "Yok"), .init(value: "true", label: "Var"),
            ]),
        ],
        knownPrices: [.init("resolution", "1k", 0.028), .init("resolution", "1.5k", 0.028), .init("resolution", "2k", 0.043)])

    /// Nano Banana 2'nin 1K ölçüleri; ötekiler bunun katıdır.
    private static let sizes: [(ratio: String, width: Int, height: Int)] = [
        ("1:1", 1024, 1024), ("16:9", 1376, 768), ("9:16", 768, 1376), ("4:3", 1200, 896), ("3:4", 896, 1200), ("3:2", 1264, 848), ("2:3", 848, 1264),
        ("5:4", 1152, 928), ("4:5", 928, 1152), ("21:9", 1584, 672), ("4:1", 2048, 512), ("1:4", 512, 2048), ("8:1", 3072, 384), ("1:8", 384, 3072),
    ]

    /// Çıkacak görselin ölçüsü, önceden biliniyorsa: "2752 × 1536".
    func outputSize(_ values: [String: String]) -> String? {
        guard id == Self.nanoBanana.id, let s = Self.sizes.first(where: { $0.ratio == values["aspectRatio"] }),
              let scale = ["512": 0.5, "1K": 1, "2K": 2, "4K": 4][values["resolution"] ?? ""] else { return nil }
        return "\(Int(Double(s.width) * scale)) × \(Int(Double(s.height) * scale))"
    }
}

/// Wiro'nun fiyat listesi: ayarlara göre dolar cinsinden ücret.
nonisolated struct ImagePrice: Equatable, Sendable {
    struct Tier: Equatable, Hashable, Sendable {
        var inputs: [String: String]
        var price: Double
        /// Gönderilen her görsel için eklenen.
        var perInput = 0.0

        init(inputs: [String: String], price: Double, perInput: Double = 0) {
            self.inputs = inputs; self.price = price; self.perInput = perInput
        }
        init(_ key: String, _ value: String, _ price: Double) { self.init(inputs: [key: value], price: price) }
    }

    var tiers: [Tier]
    /// Hesaba tanınan indirim, yüzde.
    var discount = 0.0

    /// Bir görselin tahmini ücreti; bu ayarların fiyatı bilinmiyorsa nil.
    func estimate(_ values: [String: String], inputs: Int) -> Double? {
        guard let t = tiers.first(where: { $0.inputs.allSatisfy { values[$0.key] == $0.value } }) else { return nil }
        return (t.price + Double(inputs) * t.perInput) * (1 - discount / 100)
    }

    static func text(_ dollars: Double) -> String {
        "$" + dollars.formatted(.number.precision(.fractionLength(dollars == 0 ? 0...0 : 2...4)).locale(Locale(identifier: "tr_TR")))
    }
}
