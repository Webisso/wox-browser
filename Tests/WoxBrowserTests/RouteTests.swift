import Network
import Testing
import WebKit
@testable import WoxBrowser

/// Bağlantıyı açık tutan, yanıtta bağlantının sırasını ve gelen çerezi veren sunucu.
private final class KeepAliveServer {
    private let listener: NWListener
    private var count = 0

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { c in
            c.start(queue: .main)
            MainActor.assumeIsolated { self.count += 1; self.serve(c, self.count) }
        }
        listener.start(queue: .main)
        try await eventually("sunucu") { (self.listener.port?.rawValue ?? 0) != 0 }
    }
    deinit { listener.cancel() }
    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/")! }

    private func serve(_ c: NWConnection, _ n: Int) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, _, _ in
            MainActor.assumeIsolated {
                guard let data else { return c.cancel() }
                let text = String(decoding: data, as: UTF8.self)
                let body = "\(n) \(text.contains("oturum=1") ? "çerezli" : "çerezsiz")"
                let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nSet-Cookie: oturum=1\r\nContent-Length: \(body.utf8.count)\r\n\r\n"
                c.send(content: Data((head + body).utf8), completion: .idempotent)
                self.serve(c, n)
            }
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct RouteTests {
    /// Ağ süreci bütün testlerde ortaktır, yanında koşan testlerin isteklerini keser; bu yüzden ayrı çalıştırılır.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOX_ALONE"] != nil)) func droppingOpensNewConnectionsAndKeepsSession() async throws {
        let server = try await KeepAliveServer(), store = WKWebsiteDataStore(forIdentifier: UUID())
        let w = WebEngine.makeWebView(configuration: WebEngine.makeConfiguration(store: store))
        w.load(URLRequest(url: server.url))
        try await eventually("sayfa") { !w.isLoading && w.url != nil }
        func get(_ path: String) async throws -> [String] {
            let js = "return await (await fetch(path, {cache: 'no-store'})).text()"
            let text = try await w.callAsyncJavaScript(js, arguments: ["path": path], contentWorld: .page) as? String
            return try #require(text).split(separator: " ").map(String.init)
        }
        let first = try await get("/a")
        #expect(try await get("/b") == first, "bağlantı yeniden kullanılmalı")
        func js(_ code: String) async throws -> String? { try await w.callAsyncJavaScript(code, contentWorld: .page) as? String }
        _ = try await js("sessionStorage.setItem('k', 'v'); localStorage.setItem('k', 'v'); window.ayni = '1'")
        await RouteWatch.dropConnections(of: [store], pages: [w])
        #expect(try await js("return sessionStorage.getItem('k') + window.ayni") == "v1", "sayfa yenilenmeden sürmeli")
        let after = try await get("/c")
        #expect(after[0] != first[0])
        #expect(after[1] == "çerezli")
        #expect(try await get("/d")[0] == after[0])
        w.reload()
        try await eventually("yenilendi") { try await js("return window.ayni ?? 'yeni'") == "yeni" && !w.isLoading }
        #expect(try await js("return sessionStorage.getItem('k')") == "v")
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    @Test func onlyRealRouteChangesCount() async {
        let (routes, c) = AsyncStream.makeStream(of: String.self)
        for r in [RouteWatch.direct, RouteWatch.direct, "utun6", "", "utun6", RouteWatch.direct] { c.yield(r) }
        c.finish()
        var changes = 0
        await RouteWatch.follow(routes) { changes += 1 }
        #expect(changes == 2)
    }

    @Test func currentRouteIsReported() async {
        for await _ in RouteWatch.routes() { return }
    }
}
