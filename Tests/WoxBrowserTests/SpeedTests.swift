import AppKit
import Network
import Testing
@testable import WoxBrowser

/// Hız testi uçlarını taklit eden sunucu.
private final class FakeSpeedServer {
    private let listener: NWListener
    var status = 200
    private(set) var paths: [String] = []

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { c in
            c.start(queue: .main)
            MainActor.assumeIsolated { self.head(c, Data()) }
        }
        listener.start(queue: .main)
        try await eventually("sunucu") { (self.listener.port?.rawValue ?? 0) != 0 }
    }
    deinit { listener.cancel() }
    var base: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")! }

    private func head(_ c: NWConnection, _ old: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { data, _, _, _ in
            MainActor.assumeIsolated {
                guard let data else { return c.cancel() }     // yalnızca gecikme yoklaması
                let all = old + data
                guard let end = all.firstRange(of: Data("\r\n\r\n".utf8)) else { return self.head(c, all) }
                let text = String(decoding: all[..<end.lowerBound], as: UTF8.self)
                let path = String(text.split(separator: " ")[1])
                guard path.hasPrefix("/__") else {               // yan süreçteki yerel sunucu araması
                    return c.send(content: Data("HTTP/1.1 404 X\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), contentContext: .finalMessage, isComplete: true, completion: .idempotent)
                }
                self.paths.append(path)
                if text.hasPrefix("POST") { self.drain(c) } else if self.status != 200 {
                    c.send(content: Data("HTTP/1.1 \(self.status) X\r\nContent-Length: 0\r\n\r\n".utf8), completion: .idempotent)
                } else {
                    c.send(content: Data("HTTP/1.1 200 OK\r\nContent-Length: 25000000\r\n\r\n".utf8), completion: .idempotent)
                    self.pour(c, 25_000_000)
                }
            }
        }
    }

    /// Saniyede bağlantı başına yaklaşık 10 MB verir.
    private func pour(_ c: NWConnection, _ left: Int) {
        guard left > 0 else { return }
        let n = min(left, 100_000)
        c.send(content: Data(count: n), completion: .contentProcessed { e in
            guard e == nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { MainActor.assumeIsolated { self.pour(c, left - n) } }
        })
    }

    private func drain(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { data, _, _, e in
            guard data != nil, e == nil else { return c.cancel() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { MainActor.assumeIsolated { self.drain(c) } }
        }
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct SpeedTests {
    private func make(_ s: FakeSpeedServer, file: JSONFile<[SpeedResult]>? = nil) -> SpeedTest {
        let t = SpeedTest(file: file, base: s.base)
        t.seconds = 1.5
        t.warmUp = 0.4
        t.asksOutside = false
        return t
    }

    @Test func measuresBothWaysAndRemembers() async throws {
        let server = try await FakeSpeedServer(), url = FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString).json")
        let file = JSONFile<[SpeedResult]>(url: url), t = make(server, file: file)
        t.start()
        #expect(t.isRunning)
        t.start()                                                // ikinci basış yeni test açmaz
        try await eventually("indirme") { t.phase == .download && t.current > 0 }
        try await eventually("bitti", timeout: .seconds(20)) { t.phase == .done }
        #expect(t.download! > 20 && t.upload! > 1 && t.ping! > 0 && t.ping! < 200 && t.jitter! >= 0 && t.busyPing != nil)
        #expect(server.paths.contains("/__down?bytes=25000000") && server.paths.contains("/__up"))
        let r = try #require(t.results.first)
        #expect(t.results.count == 1 && r.download == t.download && r.bytes > 1_000_000)

        let again = SpeedTest(file: file)
        again.loadResults()
        #expect(again.results.map(\.id) == [r.id])
        again.clearResults()
        #expect(file.load() == [])
        try? FileManager.default.removeItem(at: url)
    }

    @Test func stopsAndExplainsRefusals() async throws {
        let server = try await FakeSpeedServer(), t = make(server)
        t.start()
        try await eventually("indirme") { t.phase == .download }
        t.stop()
        #expect(t.phase == .idle)
        try await Task.sleep(for: .seconds(1))
        #expect(t.phase == .idle && t.results.isEmpty && t.samples.isEmpty)

        server.status = 429
        t.start()
        try await eventually("hata") { if case .failed = t.phase { true } else { false } }
        #expect(t.phase == .failed("Test sunucusu isteği kabul etmedi (429). Birkaç dakika sonra yeniden dene."))
    }

    @Test func readsThisMacsNetwork() async throws {
        let n = await LocalNetwork.read(), a = try #require(n.active)
        #expect(!a.name.isEmpty && !(a.ipv4 + a.ipv6).isEmpty && !n.hostName.isEmpty && !n.dns.isEmpty)
        #expect(!(a.ipv4 + a.ipv6).contains("127.0.0.1"))
        let real = n.usesVPN ? n.physical : n.active
        #expect(real?.mac.map { $0.wholeMatch(of: /([0-9a-f]{2}:){5}[0-9a-f]{2}/) != nil && !$0.hasPrefix("02:00:00:00") } ?? true)
        #expect(LocalNetwork.isTunnel("utun6") && !LocalNetwork.isTunnel("en0"))
    }

    @Test func readsProviderAndNumbers() {
        #expect(PublicNetwork.provider(#""14061 | US | arin | 2012-09-25 | DIGITALOCEAN-ASN - DigitalOcean, LLC, US""#) == "DigitalOcean, LLC")
        #expect(PublicNetwork.provider(#""47331 | TR | ripencc | 2008-08-01 | TTNET, TR""#) == "TTNET" && PublicNetwork.provider("") == nil)
        #expect(PublicNetwork.trace("ip=1.2.3.4\ncolo=IST\n")["colo"] == "IST" && PublicNetwork.country("NL") == "Hollanda")
        #expect(SpeedTest.megabits(12_500_000, 1) == 100 && SpeedTest.megabits(5, 0) == 0)
        #expect(SpeedTest.summary([10, 14, 12, 40]).median == 13 && abs(SpeedTest.summary([10, 14, 12]).jitter - 3) < 1e-9)
        #expect(SpeedReport.speed(9.456) == "9,46" && SpeedReport.speed(94.56) == "94,6" && SpeedReport.speed(940.4) == "940")
    }

    @Test func pageSpeedAddresses() throws {
        #expect(try PageSpeed.target(" firma.com ").get().absoluteString == "https://firma.com")
        #expect(try PageSpeed.target("https://ali:gizli@firma.com/a?b=1#c").get().absoluteString == "https://firma.com/a?b=1")
        for bad in ["localhost:3000", "http://127.0.0.1", "192.168.1.5", "10.0.0.2:80", "172.20.1.1", "firma.test", "sunucu"] {
            guard case .failure(.local) = PageSpeed.target(bad) else { Issue.record("\(bad)"); continue }
        }
        for bad in ["", "iki kelime.com", "wox://gecmis", "file:///a"] {
            guard case .failure(.invalid) = PageSpeed.target(bad) else { Issue.record("\(bad)"); continue }
        }
        let report = PageSpeed.report(URL(string: "https://firma.com/?a=1&b=2+3")!)
        #expect(report.absoluteString == "https://pagespeed.web.dev/analysis?url=https%3A%2F%2Ffirma.com%2F%3Fa%3D1%26b%3D2%2B3&form_factor=mobile&hl=tr")
        let b = Browser()
        b.measurePage()
        #expect(b.panel == .pageSpeed && b.pageSpeed.view == nil)
        b.pageSpeed.address = "localhost"
        b.pageSpeed.start(store: .nonPersistent())
        #expect(b.pageSpeed.view == nil && b.pageSpeed.problem != nil)
    }

    @Test func reopenedChatStartsFresh() {
        let b = Browser(), old = b.chats.new()
        b.chats.showInPanel(old.id)
        b.showsChat = true
        #expect(b.chats.panelID == old.id)                       // boş sohbet yeniden kullanılır
        old.draft = "yarım yazı"
        b.showsChat = false; b.showsChat = true
        #expect(b.chats.panelID == old.id)
    }

    @Test func sharesTheSidePanel() {
        let b = Browser()
        b.showsSpeed = true
        #expect(b.panel == .speed && !b.showsChat)
        b.showsImages = true
        #expect(!b.showsSpeed)
        b.showsSpeed = false                                     // başka panel açıkken onu kapatmaz
        #expect(b.showsImages)
    }
}
