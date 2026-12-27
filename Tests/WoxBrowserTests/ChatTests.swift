import AppKit
import Network
import SwiftUI
import Testing
@testable import WoxBrowser

/// Bu Mac'te çalışan küçük bir sahte Claude sunucusu.
private final class FakeClaude {
    nonisolated struct Request: Sendable { let path: String; let headers: [String: String]; let json: [String: any Sendable] }
    private let listener: NWListener
    private(set) var requests: [Request] = []
    /// Sohbet yanıtının parçaları; aralarda `gap` kadar beklenir.
    var parts = ["Merhaba", " **dünya**"]
    var ending = #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#
    var gap = Duration.zero
    var status = 200
    var failure = #"{"type":"error","error":{"type":"overloaded_error","message":"x"}}"#
    var cutsOff = false

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { c in
            c.start(queue: .main)
            MainActor.assumeIsolated { self.receive(c, Data()) }
        }
        listener.start(queue: .main)
        try await eventually("sahte sunucu") { (self.listener.port?.rawValue ?? 0) != 0 }
    }
    deinit { listener.cancel() }

    var api: ClaudeAPI { ClaudeAPI(base: URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/v1/")!) }

    private func receive(_ c: NWConnection, _ old: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, _, _ in
            MainActor.assumeIsolated {
                guard let data else { return c.cancel() }
                let all = old + data
                guard let split = all.firstRange(of: Data("\r\n\r\n".utf8)) else { return self.receive(c, all) }
                let lines = String(decoding: all[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                var headers: [String: String] = [:]
                for l in lines.dropFirst() {
                    let p = l.split(separator: ":", maxSplits: 1)
                    if p.count == 2 { headers[p[0].lowercased()] = p[1].trimmingCharacters(in: .whitespaces) }
                }
                let body = all[split.upperBound...]
                guard body.count >= Int(headers["content-length"] ?? "0")! else { return self.receive(c, all) }
                let json = (try? JSONSerialization.jsonObject(with: body) as? [String: any Sendable]) ?? [:]
                let r = Request(path: String(lines[0].split(separator: " ")[1]), headers: headers, json: json)
                // Yan süreçteki testlerin yerel sunucu araması da buraya uğrayabilir.
                if r.path.hasPrefix("/v1/") { self.requests.append(r) }
                Task { await self.answer(r, c) }
            }
        }
    }

    private func answer(_ r: Request, _ c: NWConnection) async {
        func send(_ s: String) { c.send(content: Data(s.utf8), completion: .idempotent) }
        func head(_ code: Int, _ type: String) { send("HTTP/1.1 \(code) X\r\nContent-Type: \(type)\r\nConnection: close\r\n\r\n") }
        defer { c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent) }
        if r.headers["x-api-key"]?.hasPrefix("sk-ant-dogru") != true {
            head(401, "application/json")
            return send(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#)
        }
        if r.path.hasPrefix("/v1/models") {
            head(200, "application/json")
            return send(#"{"data":[{"id":"claude-opus-5-6","display_name":"Claude Opus 5.6","max_tokens":128000},{"id":"yeni-model","display_name":"Yeni Model","max_tokens":4096}],"has_more":false}"#)
        }
        guard status == 200 else {
            head(status, "application/json")
            return send(failure)
        }
        head(200, "text/event-stream")
        func event(_ json: String) { send("event: x\ndata: \(json)\n\n") }
        event(#"{"type":"message_start","message":{"id":"m"}}"#)
        event(#"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"gizli"}}"#)
        event(#"{"type":"ping"}"#)
        for p in parts {
            event(#"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"\#(p)"}}"#)
            try? await Task.sleep(for: gap)
        }
        if cutsOff { return }
        event(ending)
        event(#"{"type":"message_stop"}"#)
    }
}

private let goodKey = "sk-ant-dogru-1234567890"

@Suite(.serialized) struct ChatTests {
    private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)") }

    private func ready(_ server: FakeClaude, folder: URL? = nil) async throws -> ChatStore {
        let account = ClaudeAccount(api: server.api)
        try await account.save(goodKey, for: nil)
        return ChatStore(folder: folder, account: account, settings: AppSettings())
    }

    @Test func keyTestAndProfiles() async throws {
        let server = try await FakeClaude(), vault = MemoryVault(), a = ClaudeAccount(vault: vault, api: server.api)
        #expect(try await a.test(goodKey) == 2)
        await #expect(throws: ClaudeError(.key, "Anahtar geçersiz ya da iptal edilmiş.")) { try await a.test("sk-ant-yanlis-123456") }
        let before = server.requests.count
        await #expect(throws: ClaudeError.self) { try await a.test("bu bir anahtar değil\n") }
        #expect(server.requests.count == before)       // bozuk yazı hiç gönderilmez

        let work = UUID(), home = UUID()
        try await a.save(goodKey, for: nil)
        try await a.save("sk-ant-dogru-is-profili", for: work)
        #expect(a.key(for: work) == "sk-ant-dogru-is-profili" && a.key(for: home) == goodKey && a.ownKey(for: home) == nil)
        #expect(!ClaudeAccount.masked(goodKey).contains("123456"))

        // Yeniden açılışta anahtarlar depodan gelir
        let b = ClaudeAccount(vault: vault, api: server.api)
        #expect(!b.isLoaded(for: work) && b.key(for: work) == nil)
        await b.load(for: work)
        #expect(b.key(for: work) == "sk-ant-dogru-is-profili")
        await b.remove(for: work)
        #expect(b.key(for: work) == goodKey)
        await b.loadModels(for: work)
        #expect(b.models(for: work).map(\.name) == ["Claude Opus 5.6", "Yeni Model"])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] == nil)) func keychain() async throws {
        let v = KeychainVault(root: folder()), other = KeychainVault(root: folder())
        try await v.write(goodKey, "deneme")
        let first = await v.read("deneme")
        try await v.write("sk-ant-ikinci_anahtar", "deneme")
        let second = await v.read("deneme"), foreign = await other.read("deneme")
        try await v.write(nil, "deneme")
        let last = await v.read("deneme")
        #expect(first == goodKey && second == "sk-ant-ikinci_anahtar" && foreign == nil && last == nil)
        await #expect(throws: ClaudeError.self) { try await v.write("a\" -T \"/x", "deneme") }
    }

    @Test func conversation() async throws {
        let server = try await FakeClaude(), dir = folder(), store = try await ready(server, folder: dir)
        await store.account.loadModels(for: nil)
        let c = store.new()
        c.send()
        #expect(c.isEmpty)      // boş mesaj gitmez
        c.draft = "  Selam Claude\nikinci satır "
        c.send()
        #expect(c.isResponding && c.draft.isEmpty && c.title == "Selam Claude")
        try await eventually("yanıt") { !c.isResponding }
        #expect(c.messages.map(\.text) == ["Selam Claude\nikinci satır", "Merhaba **dünya**"] && c.error == nil && c.messages[1].note == nil)

        // Panel yeniden açılınca boş sohbet gelir, eskisi listede kalır.
        store.showInPanel(c.id)
        store.startFresh()
        #expect(store.panelID != c.id && store.panel?.isEmpty == true && store.list.contains { $0.id == c.id })

        let r = try #require(server.requests.last)
        #expect(r.path == "/v1/messages" && r.headers["x-api-key"] == goodKey && r.headers["anthropic-version"] == "2026-10-21")
        #expect(r.json["model"] as? String == "claude-opus-5-6" && r.json["stream"] as? Bool == true && r.json["fallbacks"] as? String == "default")

        // Başka model: kendi sınırı ve önceki mesajlarla
        c.model = "yeni-model"
        c.draft = "devam"
        c.send()
        try await eventually("ikinci yanıt") { !c.isResponding }
        let second = try #require(server.requests.last)
        #expect((second.json["messages"] as? [[String: Any]])?.map { $0["role"] as? String } == ["user", "assistant", "user"])
        #expect(second.json["max_tokens"] as? Int == 4096 && second.json["fallbacks"] == nil && second.headers["anthropic-beta"] == nil)
        c.regenerate()
        try await eventually("yeniden yanıt") { !c.isResponding }
        #expect(c.messages.count == 4)

        // Yeniden açılışta geçmişten gelir
        let again = ChatStore(folder: dir, account: store.account, settings: AppSettings())
        await again.loadList()
        #expect(again.list.map(\.title) == ["Selam Claude"])
        let old = again.conversation(c.id)
        #expect(old.messages == c.messages && old.model == "yeni-model")
        again.delete(c.id)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(again.list.isEmpty && left.isEmpty)
    }

    @Test func stoppingAndErrors() async throws {
        let server = try await FakeClaude(), store = try await ready(server)
        func ask(_ c: Conversation) async throws {
            c.draft = "soru"
            c.send()
            try await eventually("bitti") { !c.isResponding }
        }
        // Durdurunca yazılan kadarı kalır
        server.gap = .milliseconds(300)
        let a = store.new()
        a.draft = "soru"
        a.send()
        try await eventually("ilk parça") { a.streaming == "Merhaba" }
        a.stop()
        #expect(!a.isResponding && a.messages.last?.text == "Merhaba" && a.messages.last?.note == "Durdurdun.")
        server.gap = .zero

        server.cutsOff = true
        let b = store.new()
        try await ask(b)
        #expect(b.error?.kind == .network && b.messages.last?.note == "Yanıt yarıda kesildi.")
        server.cutsOff = false

        server.ending = #"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#
        let c = store.new()
        try await ask(c)
        #expect(c.messages.count == 1 && c.error != nil && c.canRetry)
        server.ending = #"{"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#
        c.retry()
        try await eventually("yeniden") { !c.isResponding }
        #expect(c.messages.count == 2 && c.error == nil && c.messages[1].note?.contains("sınır") == true)

        server.status = 529
        let d = store.new()
        try await ask(d)
        #expect(d.error?.kind == .busy && d.canRetry)
        server.status = 400
        server.failure = #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low"}}"#
        d.retry()
        try await eventually("kredi") { !d.isResponding }
        #expect(d.error?.kind == .credit)

        let empty = ChatStore(account: ClaudeAccount(api: server.api), settings: AppSettings()), e = empty.new()
        try await ask(e)
        #expect(e.error?.kind == .key && e.canRetry)
    }

    @Test func tabsAndPanel() async throws {
        let session = JSONFile<Session>(url: folder().appending(path: "s.json"))
        let b = Browser(sessionFile: session)
        let id = b.chats.new().id
        b.showChat(id)
        #expect(b.tabs.count == 1 && b.active.internalPage == .chat && InternalPage.chatID(b.active.url) == id)
        b.showChat(UUID())
        #expect(b.tabs.count == 2)
        b.showChat(id)
        #expect(b.tabs.count == 2 && InternalPage.chatID(b.active.url) == id)
        b.saveSession()
        #expect(InternalPage.chatID(Browser(sessionFile: session).active.url) == id)
        #expect(AddressParser.url(for: "wox://sohbet", engine: .google)?.absoluteString == "wox://sohbet")

        let web = Browser(), site = try Site(["a.html": "<title>A</title>a"]), w = host(web)
        defer { w.close() }
        web.active.load(site["a.html"])
        try await eventually("sayfa") { web.active.title == "A" && !web.active.isLoading }
        w.layoutIfNeeded()
        let page = try #require(web.active.webView), wide = page.frame.width
        web.showsChat = true
        try await eventually("bölündü") { w.layoutIfNeeded(); return page.frame.width < wide - 200 }
        #expect(web.active.webView === page && web.chats.panelID != nil)     // sayfa yeniden yüklenmez
        web.showsChat = false
        try await eventually("geri geldi") { w.layoutIfNeeded(); return page.frame.width == wide }
        #expect(ChatSplit<EmptyView>.width(5000, in: 1000) == 760 && ChatSplit<EmptyView>.width(10, in: 1000) == 280)
    }

    /// Panel açılınca imleç yazı kutusuna geçer, Return gönderir.
    @Test func composerKeys() async throws {
        let server = try await FakeClaude(), store = try await ready(server), b = Browser(chats: store), w = host(b)
        defer { w.close() }
        w.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(300))      // yeni sekme odağı adres çubuğuna verir
        b.showsChat = true
        try await eventually("yazı kutusu odakta", timeout: .seconds(4)) {
            w.layoutIfNeeded()
            guard let editor = w.firstResponder as? NSTextView else { return false }
            return store.panelID != nil && !(editor.delegate is AddressField.Field) && editor.convert(editor.bounds, to: nil).minX > 600
        }
        let c = store.panel!
        func press() {
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        }
        func type(_ s: String) { (w.firstResponder as? NSTextView)?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        type("bir")
        try await eventually("yazıldı") { c.draft == "bir" }
        press()
        try await eventually("gönderildi") { c.messages.first?.text == "bir" && c.draft.isEmpty }
        try await eventually("yanıt") { !c.isResponding && c.messages.count == 2 }
    }

    @Test func resizingPanel() async throws {
        let site = try Site(["a.html": "<title>A</title>a"]), b = Browser(), w = host(b)
        defer { w.close() }
        b.active.load(site["a.html"])
        b.showsChat = true
        try await eventually("panel") { w.layoutIfNeeded(); return b.active.title == "A" && find(SplitHandle.Handle.self, in: w.contentView) != nil }
        let handle = find(SplitHandle.Handle.self, in: w.contentView)!, content = w.contentView!
        // Şeridin sayfa üstündeki yarısında da fareyi web sayfası değil tutamak almalı.
        for x in [1.5, 7.5] {
            let p = handle.convert(NSPoint(x: x, y: 100), to: nil)
            #expect(content.hitTest(content.superview!.convert(p, from: nil)) === handle)
        }
        func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 200), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let start = handle.convert(NSPoint(x: 4, y: 0), to: nil).x
        handle.mouseDown(with: event(.leftMouseDown, start))
        for x in [20.0, 60, 100] {
            handle.mouseDragged(with: event(.leftMouseDragged, start - x))
            try await Task.sleep(for: .milliseconds(30))
        }
        handle.mouseUp(with: event(.leftMouseUp, start - 100))
        #expect(abs(b.settings.values.chatWidth - 480) < 1)
        try await eventually("sayfa daraldı") { w.layoutIfNeeded(); return abs(handle.convert(NSPoint(x: 4, y: 0), to: nil).x - (start - 100)) < 2 }
    }

    @Test func markdown() {
        let text = """
        # Başlık
        Bir **kalın**
        satır

        - bir
          - iki
        1. üç
           devamı
        > alıntı
        ---
        ```swift
        let a = 1

        # yorum
        ```
        | A | B |
        |---|:-:|
        | 1 | x\\|y |
        | 2 |
        son
        """
        #expect(Markdown.parse(text) == [
            .heading(1, "Başlık"), .paragraph("Bir **kalın**\nsatır"), .item(level: 0, marker: "•", text: "bir"), .item(level: 1, marker: "•", text: "iki"),
            .item(level: 0, marker: "1.", text: "üç\ndevamı"), .quote("alıntı"), .rule, .code(language: "swift", text: "let a = 1\n\n# yorum"),
            .table([["A", "B"], ["1", "x|y"], ["2", ""]]), .paragraph("son"),
        ])
        #expect(Markdown.parse("```\nyarım") == [.code(language: "", text: "yarım")])      // yanıt hâlâ yazılıyor
        #expect(Markdown.parse("") == [])
        let links = Markdown.inline("[a](https://a.com) [b](javascript:alert(1)) [c](file:///etc/passwd)")
        #expect(links.runs.compactMap(\.link).map(\.absoluteString) == ["https://a.com"])
    }
}
