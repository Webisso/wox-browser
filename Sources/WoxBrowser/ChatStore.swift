import Foundation
import Observation

nonisolated struct ChatMessage: Codable, Equatable, Identifiable, Sendable {
    enum Role: String, Codable, Sendable { case user, assistant }
    var id = UUID()
    let role: Role
    var text: String
    /// Yanıtın altındaki kısa açıklama (yarıda kesildi gibi).
    var note: String?
}

/// Diskteki bir sohbet; her biri ayrı dosyada durur.
nonisolated struct SavedChat: Codable, Sendable {
    let id: UUID
    var title: String
    var model: String
    var updated: Date
    var messages: [ChatMessage]
}

/// Listede görünen kadarı.
nonisolated struct ChatSummary: Decodable, Equatable, Identifiable, Sendable {
    let id: UUID
    var title: String
    var updated: Date
}

/// Açık bir sohbet. Panelde ve sekmede aynı anda gösterilebilir.
@Observable
final class Conversation: Identifiable {
    let id: UUID
    private(set) var messages: [ChatMessage] = []
    private(set) var title = ""
    var model: String {
        didSet { if model != oldValue { store?.modelChanged(self) } }
    }
    var draft = ""
    /// Yazılmakta olan yanıt. Ayrı durur ki her parçada eski mesajlar yeniden çizilmesin.
    private(set) var streaming: String?
    private(set) var error: ClaudeError?
    private(set) var updated = Date.now

    @ObservationIgnored private weak var store: ChatStore?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var received = ""

    init(id: UUID, model: String, store: ChatStore) {
        self.id = id
        self.model = model
        self.store = store
    }

    init(_ saved: SavedChat, store: ChatStore) {
        id = saved.id
        model = saved.model
        messages = saved.messages
        title = saved.title
        updated = saved.updated
        self.store = store
    }

    var saved: SavedChat { SavedChat(id: id, title: title, model: model, updated: updated, messages: messages) }
    var isEmpty: Bool { messages.isEmpty }
    var isResponding: Bool { streaming != nil }
    /// Son mesaj yanıtsız kaldıysa yeniden istenebilir.
    var canRetry: Bool { !isResponding && messages.last?.role == .user }

    static func title(from text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return line.count > 60 ? line.prefix(60).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isResponding else { return }
        draft = ""
        if messages.isEmpty { title = Self.title(from: text) }
        messages.append(ChatMessage(role: .user, text: text))
        changed()
        respond()
    }

    func retry() { if canRetry { respond() } }

    /// Son yanıtı atıp aynı soruyu yeniden sorar.
    func regenerate() {
        guard !isResponding, messages.last?.role == .assistant, messages.dropLast().last?.role == .user else { return }
        messages.removeLast()
        respond()
    }

    private func respond() {
        guard let store else { return }
        error = nil
        streaming = ""
        received = ""
        task = Task { [weak self] in
            var reason: String?, failure: ClaudeError?
            do {
                guard let events = await store.reply(for: self) else { throw ClaudeError(.key, "Önce Ayarlar'dan bir Claude API anahtarı gir.") }
                var shown = ContinuousClock.now
                for try await event in events {
                    guard let self, !Task.isCancelled else { return }
                    switch event {
                    case .text(let t):
                        self.received += t
                        // Ekran saniyede en çok 20 kez yenilenir.
                        if ContinuousClock.now - shown > .milliseconds(50) || self.streaming == "" {
                            self.streaming = self.received
                            shown = .now
                        }
                    case .stopped(let r): reason = r
                    }
                }
            } catch { failure = ClaudeError.from(error) }
            guard !Task.isCancelled else { return }
            self?.finish(reason: reason, failure: failure)
        }
    }

    private func finish(reason: String?, failure: ClaudeError?) {
        task = nil
        streaming = nil
        error = failure
        if reason == "refusal" {
            received = ""       // reddedilen yanıtın yarım metni kullanılmaz
            error = ClaudeError(.other, "Claude bu isteği yanıtlamadı. Soruyu başka türlü sormayı ya da başka bir model seçmeyi dene.")
        }
        let note: String? = switch reason {
        case "max_tokens": "Yanıt uzunluk sınırında kesildi. “Devam et” yazabilirsin."
        case "model_context_window_exceeded": "Sohbet modelin sınırına ulaştı. Yeni bir sohbet başlat."
        default: failure == nil ? nil : "Yanıt yarıda kesildi."
        }
        if !received.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.append(ChatMessage(role: .assistant, text: received, note: note))
        } else if error == nil {
            error = ClaudeError(.other, note ?? "Claude boş bir yanıt gönderdi. Yeniden dene.")
        }
        received = ""
        changed()
    }

    /// O ana kadar yazılan yanıt sohbette kalır.
    func stop() {
        guard isResponding else { return }
        task?.cancel()
        task = nil
        streaming = nil
        if !received.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.append(ChatMessage(role: .assistant, text: received, note: "Durdurdun."))
        }
        received = ""
        changed()
    }

    private func changed() {
        updated = .now
        store?.save(self)
    }
}

/// Bir profilin sohbetleri. Klasör verilmezse (geçici pencere) hiçbir şey diske yazılmaz.
@Observable
final class ChatStore {
    /// En yeniden eskiye.
    private(set) var list: [ChatSummary] = []
    /// Panelde açık olan sohbet.
    private(set) var panelID: Conversation.ID?

    let account: ClaudeAccount
    let profile: Profile.ID?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let folder: URL?
    @ObservationIgnored private var open: [Conversation.ID: Conversation] = [:]
    @ObservationIgnored private var hasList = false

    init(folder: URL? = nil, account: ClaudeAccount = ClaudeAccount(), profile: Profile.ID? = nil, settings: AppSettings) {
        self.folder = folder
        self.account = account
        self.profile = profile
        self.settings = settings
    }

    private func file(_ id: UUID) -> URL? { folder?.appending(path: "\(id.uuidString.lowercased()).json") }

    /// Liste ilk gerektiğinde arka planda okunur.
    func loadList() async {
        guard let folder, !hasList else { return }
        hasList = true
        let found = await Self.read(folder)
        let known = Set(list.map(\.id))
        list = (list + found.filter { !known.contains($0.id) }).sorted { $0.updated > $1.updated }
    }

    @concurrent private nonisolated static func read(_ folder: URL) async -> [ChatSummary] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(ChatSummary.self, from: Data(contentsOf: $0)) }
    }

    /// Bilinmeyen kimlik boş bir sohbet açar.
    func conversation(_ id: Conversation.ID) -> Conversation {
        if let c = open[id] { return c }
        let saved = file(id).flatMap { JSONFile<SavedChat>(url: $0).load() }
        let c = saved.map { Conversation($0, store: self) } ?? Conversation(id: id, model: settings.values.chatModel, store: self)
        open[id] = c
        return c
    }

    func new() -> Conversation { conversation(UUID()) }

    var panel: Conversation? { panelID.map(conversation) }
    func showInPanel(_ id: Conversation.ID) { panelID = id }
    /// Panel yeniden açılınca boş sohbet gelir; süren yanıt ve gönderilmemiş yazı bırakılmaz.
    func startFresh() {
        guard let c = panel, !c.isEmpty, !c.isResponding, c.draft.isEmpty else { return }
        panelID = new().id
    }

    fileprivate func save(_ c: Conversation) {
        guard !c.isEmpty else { return }
        list.removeAll { $0.id == c.id }
        list.insert(ChatSummary(id: c.id, title: c.title, updated: c.updated), at: 0)
        write(c)
    }

    private func write(_ c: Conversation) {
        guard let url = file(c.id), !c.isEmpty else { return }
        do { try JSONFile<SavedChat>(url: url).save(c.saved) } catch { NSLog("Sohbet kaydedilemedi: \(error)") }
    }

    fileprivate func modelChanged(_ c: Conversation) {
        settings.values.chatModel = c.model
        write(c)
    }

    func delete(_ id: Conversation.ID) {
        open[id]?.stop()
        open[id] = nil
        list.removeAll { $0.id == id }
        if let url = file(id) { try? FileManager.default.removeItem(at: url) }
        if panelID == id { panelID = new().id }
    }

    func stopAll() { open.values.forEach { $0.stop() } }

    /// Anahtar yoksa nil.
    fileprivate func reply(for c: Conversation?) async -> AsyncThrowingStream<ClaudeAPI.Event, Error>? {
        await account.load(for: profile)
        guard let c, let key = account.key(for: profile) else { return nil }
        let model = account.models(for: profile).first { $0.id == c.model } ?? ClaudeModel(id: c.model, name: c.model)
        return account.api.reply(to: c.messages.map { .init(role: $0.role.rawValue, content: $0.text) }, system: Self.system(), model: model, key: key)
    }

    static func system(_ now: Date = .now) -> String {
        """
        You are chatting with the user in the side panel of WoxBrowser, a macOS web browser. You cannot see their open pages or browse the web; \
        if a question needs that, ask them to paste the text. Reply in the language they write in. The panel is narrow, so keep answers compact. \
        Markdown is rendered (headings, lists, tables, code blocks); LaTeX is not. Today is \(now.formatted(.iso8601.year().month().day())).
        """
    }
}
