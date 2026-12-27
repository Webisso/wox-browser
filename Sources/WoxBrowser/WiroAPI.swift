import CryptoKit
import Foundation

/// Bir Wiro projesinin anahtarı. Projenin doğrulaması "API Key Only" ise secret boş kalabilir.
nonisolated struct WiroKeys: Equatable, Sendable {
    var key: String
    var secret = ""

    var isPlausible: Bool { key.wholeMatch(of: Self.allowed) != nil && (secret.isEmpty || secret.wholeMatch(of: Self.allowed) != nil) }
    private static var allowed: Regex<Substring> { /[A-Za-z0-9_\-.+\/=]{8,300}/ }

    /// Anahtar Zinciri'nde tek kayıtta durur: "anahtar:secret".
    var stored: String { "\(key):\(secret)" }
    init(key: String, secret: String = "") { self.key = key; self.secret = secret }
    init?(stored: String) {
        let p = stored.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let k = p.first, !k.isEmpty else { return nil }
        self.init(key: String(k), secret: p.count > 1 ? String(p[1]) : "")
    }

    /// İmza: HMAC-SHA256(anahtar: API key, metin: secret + nonce)
    func headers(nonce: String = String(Int(Date.now.timeIntervalSince1970))) -> [String: String] {
        guard !secret.isEmpty else { return ["x-api-key": key] }
        let mac = HMAC<SHA256>.authenticationCode(for: Data((secret + nonce).utf8), using: SymmetricKey(data: Data(key.utf8)))
        return ["x-api-key": key, "x-nonce": nonce, "x-signature": mac.map { String(format: "%02x", $0) }.joined()]
    }
}

nonisolated struct WiroError: LocalizedError, Equatable {
    enum Kind { case key, credit, busy, network, other }
    let kind: Kind
    let errorDescription: String?

    init(_ kind: Kind, _ text: String) { self.kind = kind; errorDescription = text }

    /// Wiro hataların çoğunu 200 ile gönderir; `code` alanına bakılır.
    init(status: Int, code: Int?, message: String) {
        let detail = message.isEmpty ? "" : " \(message)"
        switch (status, code) {
        case (401, _) where message.localizedCaseInsensitiveContains("signature"):
            self.init(.key, "Bu proje imzalı istek istiyor. API secret alanını da doldur ya da değerini denetle.")
        case (401, _), (_, 98), (_, 99): self.init(.key, "API anahtarı ya da secret geçersiz.")
        case (403, _): self.init(.key, "Bu anahtarın izni yok.\(detail)")
        case (_, 97): self.init(.credit, "Wiro hesabındaki bakiye yetersiz. Wiro panelinden bakiye ekleyebilirsin.")
        case (_, 93): self.init(.credit, "Wiro'da belirlenen harcama sınırına ulaşıldı.\(detail)")
        case (_, 92): self.init(.other, "Hesabın kuralları bu modeli engelliyor.\(detail)")
        case (_, 96), (429, _): self.init(.busy, "Aynı anda çalışabilecek iş sayısına ulaşıldı. Süren iş bitince yeniden dene.")
        case (_, 120): self.init(.other, "Wiro isteği kabul etmedi.\(detail)")
        default: self.init(.other, "Wiro yanıt veremedi\(status == 200 ? "" : " (\(status))").\(detail)")
        }
    }

    static func from(_ error: Error) -> WiroError {
        if let e = error as? WiroError { return e }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet: return WiroError(.network, "İnternet bağlantısı yok.")
        case .timedOut: return WiroError(.network, "Wiro zamanında yanıt vermedi.")
        case nil: return WiroError(.other, error.localizedDescription)
        default: return WiroError(.network, "Bağlantı kurulamadı ya da yarıda kesildi.")
        }
    }
}

/// Gönderilecek görsel dosyası.
nonisolated struct ImageUpload: Equatable, Sendable {
    let name: String
    let type: String
    let data: Data
}

/// Wiro API'si. Anahtar yalnızca bu adrese gider; sonuç dosyaları anahtarsız indirilir.
nonisolated struct WiroAPI: Sendable {
    /// Sunucudaki bir işin durumu.
    struct Progress: Sendable, Equatable {
        enum State: Equatable, Sendable { case queued, running, finished, failed(String), cancelled }
        var state: State
        var outputs: [URL] = []
        /// Hesaptan düşen ücret; iş bittikten kısa süre sonra belli olur.
        var charged: Double?
        var seconds: Double?
    }

    var base = URL(string: "https://api.wiro.ai/v1/")!

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral     // çerez ve önbellek tutulmaz
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 900
        return URLSession(configuration: c)
    }()

    // MARK: İstekler

    /// Anahtarı ücretsiz bir istekle dener.
    func check(_ keys: WiroKeys) async throws {
        struct Reply: Decodable {}
        let _: Reply = try await post("Wallet/List", [:], keys)
    }

    /// Modelin güncel fiyatı. Anahtar verilirse hesabın indirimi de gelir.
    func price(_ model: ImageModel, keys: WiroKeys?) async throws -> ImagePrice {
        struct Reply: Decodable {
            struct Tool: Decodable {
                struct Tier: Decodable { let inputs: [String: Loose]?; let price: Loose; let priceInput: Loose? }
                let dynamicprice: [Tier]?
                let discount: Loose?
            }
            let tool: [Tool]
        }
        let slug = model.id.split(separator: "/").map(String.init)
        let r: Reply = try await post("Tool/Detail", ["slugowner": slug[0], "slugproject": slug[1]], keys)
        let tiers = (r.tool.first?.dynamicprice ?? []).compactMap { t in
            t.price.number.map { ImagePrice.Tier(inputs: (t.inputs ?? [:]).mapValues(\.text), price: $0, perInput: t.priceInput?.number ?? 0) }
        }
        guard !tiers.isEmpty else { throw WiroError(.other, "Fiyat okunamadı.") }
        return ImagePrice(tiers: tiers, discount: r.tool.first?.discount?.number ?? 0)
    }

    /// İşi başlatır, kimliğini verir. Ücretli olduğu için hata olursa kendiliğinden yinelenmez.
    func run(_ model: ImageModel, prompt: String, values: [String: String], images: [ImageUpload], keys: WiroKeys) async throws -> String {
        struct Reply: Decodable { let taskid: Loose }
        var fields = values
        fields["prompt"] = prompt
        let r: Reply
        if images.isEmpty {
            r = try await post("Run/\(model.id)", fields, keys)
        } else {
            let boundary = "wox-\(UUID().uuidString)"
            r = try await send("Run/\(model.id)", body: Self.form(fields, images, boundary: boundary), type: "multipart/form-data; boundary=\(boundary)", keys)
        }
        return r.taskid.text
    }

    static func form(_ fields: [String: String], _ images: [ImageUpload], boundary: String) -> Data {
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        for i in images {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"inputImage\"; filename=\"\(i.name)\"\r\nContent-Type: \(i.type)\r\n\r\n")
            body.append(i.data)
            add("\r\n")
        }
        add("--\(boundary)--\r\n")
        return body
    }

    func progress(_ task: String, keys: WiroKeys) async throws -> Progress {
        struct Reply: Decodable {
            struct Task: Decodable {
                struct Output: Decodable { let url: String? }
                let status: String
                let pexit: Loose?
                let debugerror: String?
                let outputs: [Output]?
                let chargedcost: Loose?
                let elapsedseconds: Loose?
            }
            let tasklist: [Task]
        }
        let r: Reply = try await post("Task/Detail", ["taskid": task], keys)
        guard let t = r.tasklist.first else { throw WiroError(.other, "Wiro bu işi bulamadı.") }
        let outputs = (t.outputs ?? []).compactMap { $0.url.flatMap(URL.init(string:)) }
        let state: Progress.State = switch t.status {
        case "task_cancel": .cancelled
        case "task_queue": .queued
        case "task_postprocess_end":
            if (t.pexit?.text ?? "0") == "0", !outputs.isEmpty { .finished } else { .failed(Self.reason(t.debugerror)) }
        default: .running
        }
        return Progress(state: state, outputs: outputs, charged: t.chargedcost?.number, seconds: t.elapsedseconds?.number)
    }

    private static func reason(_ raw: String?) -> String {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Model görsel üretmedi. İsteği başka türlü yazmayı ya da öteki modeli dene." : "Model görsel üretemedi: \(text.prefix(300))"
    }

    /// Sıradaki iş iptal edilir, çalışan durdurulur.
    func stop(_ task: String, isQueued: Bool, keys: WiroKeys) async throws {
        struct Reply: Decodable {}
        let _: Reply = try await post(isQueued ? "Task/Cancel" : "Task/Kill", ["taskid": task], keys)
    }

    func file(_ url: URL) async throws -> Data {
        guard url.scheme == "https" || url.host() == base.host() else { throw WiroError(.other, "Sonuç dosyasının adresi güvenli değil.") }
        let (data, response) = try await Self.session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { throw WiroError(.other, "Görsel Wiro'dan indirilemedi.") }
        return data
    }

    // MARK: Taşıma

    private func post<R: Decodable>(_ path: String, _ json: [String: String], _ keys: WiroKeys?) async throws -> R {
        try await send(path, body: JSONEncoder().encode(json), type: "application/json", keys)
    }

    private func send<R: Decodable>(_ path: String, body: Data, type: String, _ keys: WiroKeys?) async throws -> R {
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = "POST"
        r.setValue(type, forHTTPHeaderField: "Content-Type")
        for (k, v) in keys?.headers() ?? [:] { r.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await Self.session.upload(for: r, from: body)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let status = try? JSONDecoder().decode(Status.self, from: data)
        guard code == 200, status?.result == true, let value = try? JSONDecoder().decode(R.self, from: data) else {
            let e = status?.errors?.first
            throw WiroError(status: code, code: e?.code?.number.map { Int($0) }, message: e?.message ?? "")
        }
        return value
    }
}

/// Her yanıtta bulunan bölüm.
private nonisolated struct Status: Decodable {
    struct Problem: Decodable { let code: Loose?; let message: String? }
    let result: Bool?
    let errors: [Problem]?
}

/// Wiro aynı alanı bazen sayı bazen yazı olarak gönderir.
private nonisolated struct Loose: Decodable {
    let text: String
    var number: Double? { Double(text) }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) { text = s }
        else if let b = try? c.decode(Bool.self) { text = String(b) }
        else if let i = try? c.decode(Int.self) { text = String(i) }
        else { text = String(try c.decode(Double.self)) }
    }
}
