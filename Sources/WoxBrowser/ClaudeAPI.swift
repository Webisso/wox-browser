import Foundation

nonisolated struct ClaudeModel: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    /// Modelin tek yanıtta yazabileceği en çok jeton.
    var maxTokens = 64_000

    static let standard = ClaudeModel(id: "claude-opus-5-6", name: "Claude Opus 5.6")
    /// Hesabın listesi gelene kadar gösterilenler.
    static let known = [standard, ClaudeModel(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6"),
                        ClaudeModel(id: "claude-haiku-5-5", name: "Claude Haiku 5.5"), ClaudeModel(id: "claude-fable-5-2", name: "Claude Fable 5.2")]

    /// Yanıtlamayı reddederse Anthropic'in önerdiği başka modele geçebilenler.
    var hasFallback: Bool {
        ["claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-6", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-6", "claude-sonnet-5-5"].contains(id)
    }
}

nonisolated struct ClaudeError: LocalizedError, Equatable {
    enum Kind { case key, credit, busy, network, other }
    let kind: Kind
    let errorDescription: String?

    init(_ kind: Kind, _ text: String) { self.kind = kind; errorDescription = text }

    /// API'nin hata cevabı: `{"error": {"type": …, "message": …}}`
    init(status: Int?, body: Data) {
        struct Reply: Decodable { struct Detail: Decodable { let type: String; let message: String }; let error: Detail }
        let detail = (try? JSONDecoder().decode(Reply.self, from: body))?.error
        let message = detail?.message ?? ""
        switch (status, detail?.type) {
        case (401, _), (_, "authentication_error"): self.init(.key, "Anahtar geçersiz ya da iptal edilmiş.")
        case (402, _), (_, "billing_error"): self.init(.credit, "Hesapta kullanılabilir kredi yok. Claude Console'daki Billing sayfasından ekleyebilirsin.")
        case _ where message.localizedCaseInsensitiveContains("credit balance"):
            self.init(.credit, "Hesapta kullanılabilir kredi yok. Claude Console'daki Billing sayfasından ekleyebilirsin.")
        case (403, _), (_, "permission_error"): self.init(.key, "Bu anahtarın izni yok. \(message)")
        case (429, _), (_, "rate_limit_error"): self.init(.busy, "Kullanım sınırına ulaşıldı. Biraz sonra yeniden dene.")
        case (529, _), (_, "overloaded_error"): self.init(.busy, "Claude şu an çok yoğun. Biraz sonra yeniden dene.")
        case (404, _): self.init(.other, "Bu model hesabında kullanılamıyor. Başka bir model seç.")
        default: self.init(.other, "Claude yanıt veremedi\(status.map { " (\($0))" } ?? ""). \(message)".trimmingCharacters(in: .whitespaces))
        }
    }

    static func from(_ error: Error) -> ClaudeError {
        if let e = error as? ClaudeError { return e }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet: return ClaudeError(.network, "İnternet bağlantısı yok.")
        case .timedOut: return ClaudeError(.network, "Claude zamanında yanıt vermedi. Yeniden dene.")
        default: return ClaudeError(.network, "Bağlantı kurulamadı ya da yarıda kesildi. Yeniden dene.")
        }
    }
}

/// Claude API'sine doğrudan HTTPS ile bağlanır. Anahtar yalnızca bu adrese gider.
nonisolated struct ClaudeAPI: Sendable {
    enum Event: Equatable, Sendable { case text(String), stopped(String?) }
    struct Turn: Encodable, Sendable { let role: String; let content: String }

    var base = URL(string: "https://api.anthropic.com/v1/")!
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral     // çerez ve önbellek tutulmaz
        c.timeoutIntervalForRequest = 180             // iki veri arasındaki en uzun bekleme
        c.timeoutIntervalForResource = 3600
        return URLSession(configuration: c)
    }()

    private func request(_ path: String, key: String) -> URLRequest {
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        return r
    }

    /// Hesabın kullanabildiği modeller. Ücretsizdir; anahtarın doğruluğu da bununla denenir.
    @concurrent func models(key: String) async throws -> [ClaudeModel] {
        struct Reply: Decodable {
            struct Model: Decodable { let id: String; let display_name: String?; let max_tokens: Int? }
            let data: [Model]
        }
        do {
            var r = request("models?limit=100", key: key)
            r.timeoutInterval = 20
            let (data, response) = try await Self.session.data(for: r)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw ClaudeError(status: status, body: data) }
            return try JSONDecoder().decode(Reply.self, from: data).data.map {
                ClaudeModel(id: $0.id, name: $0.display_name ?? $0.id, maxTokens: min($0.max_tokens ?? 8192, 64_000))
            }
        } catch is DecodingError { throw ClaudeError(.other, "Claude'dan beklenmeyen bir cevap geldi.") } catch { throw ClaudeError.from(error) }
    }

    /// Yanıtı yazıldıkça verir.
    func reply(to turns: [Turn], system: String, model: ClaudeModel, key: String) -> AsyncThrowingStream<Event, Error> {
        struct Body: Encodable {
            struct Cache: Encodable { let type = "ephemeral" }
            let model: String, max_tokens: Int, system: String, messages: [Turn]
            let stream = true
            let cache_control = Cache()        // uzun sohbette önceki mesajlar ucuza okunur
            let fallbacks: String?
        }
        return AsyncThrowingStream { out in
            let task = Task.detached {
                do {
                    var r = request("messages", key: key)
                    r.httpMethod = "POST"
                    r.setValue("application/json", forHTTPHeaderField: "content-type")
                    if model.hasFallback { r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
                    r.httpBody = try JSONEncoder().encode(Body(model: model.id, max_tokens: model.maxTokens, system: system, messages: turns,
                                                               fallbacks: model.hasFallback ? "default" : nil))
                    let (bytes, response) = try await Self.session.bytes(for: r)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var body = Data()
                        for try await b in bytes.prefix(100_000) { body.append(b) }
                        throw ClaudeError(status: status, body: body)
                    }
                    var reader = EventReader()
                    for try await line in bytes.lines {
                        if let event = try reader.read(line) { out.yield(event) }
                        if reader.isFinished { break }
                    }
                    guard reader.isFinished else { throw URLError(.networkConnectionLost) }
                    out.finish()
                } catch { out.finish(throwing: error is CancellationError ? error : ClaudeError.from(error)) }
            }
            out.onTermination = { _ in task.cancel() }
        }
    }

    /// Sunucunun olay akışındaki satırları okur; tanımadığı olayları atlar.
    struct EventReader {
        private struct Line: Decodable {
            struct Delta: Decodable { let type: String?; let text: String?; let stop_reason: String? }
            let type: String
            let delta: Delta?
        }
        private(set) var isFinished = false

        mutating func read(_ line: String) throws -> Event? {
            guard line.hasPrefix("data:") else { return nil }
            let data = Data(line.dropFirst(5).utf8)
            guard let e = try? JSONDecoder().decode(Line.self, from: data) else { return nil }
            switch e.type {
            case "content_block_delta" where e.delta?.type == "text_delta": return e.delta?.text.map(Event.text)
            case "message_delta": return .stopped(e.delta?.stop_reason)
            case "message_stop": isFinished = true
            case "error": throw ClaudeError(status: nil, body: data)
            default: break
            }
            return nil
        }
    }
}
