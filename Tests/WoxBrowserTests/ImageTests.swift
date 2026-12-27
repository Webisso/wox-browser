import AppKit
import Network
import SwiftUI
import Testing
@testable import WoxBrowser

func picture(_ w: Int, _ h: Int, _ color: NSColor = .systemTeal, type: NSBitmapImageRep.FileType = .png) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: w / 4, y: h / 4, width: w / 2, height: h / 2)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: type, properties: [:])!
}

/// Bu Mac'te çalışan küçük bir sahte Wiro sunucusu.
final class FakeWiro {
    nonisolated struct Request: Sendable { let path: String; let headers: [String: String]; let body: Data }
    private let listener: NWListener
    private(set) var requests: [Request] = []
    /// Her durum sorusunda sıradaki; sonuncusu yinelenir.
    var steps = ["task_queue", "task_start", "task_postprocess_end"]
    var pexit = "0"
    /// Ücret bu kadar sorudan sonra belli olur.
    var costAfter = 4
    var asked = 0
    var runError: String?
    var output = picture(64, 48, .systemOrange)
    var signed = true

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

    var root: String { "http://127.0.0.1:\(listener.port!.rawValue)" }
    var api: WiroAPI { WiroAPI(base: URL(string: "\(root)/v1/")!) }
    func bodies(_ path: String) -> [String] { requests.filter { $0.path == path }.map { String(decoding: $0.body, as: UTF8.self) } }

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
                let r = Request(path: String(lines[0].split(separator: " ")[1]), headers: headers, body: Data(body))
                self.requests.append(r)
                let (status, reply) = self.answer(r)
                c.send(content: Data("HTTP/1.1 \(status) X\r\nContent-Length: \(reply.count)\r\nConnection: close\r\n\r\n".utf8) + reply,
                       contentContext: .finalMessage, isComplete: true, completion: .idempotent)
            }
        }
    }

    private func answer(_ r: Request) -> (Int, Data) {
        func json(_ s: String, _ status: Int = 200) -> (Int, Data) { (status, Data(s.utf8)) }
        func bad(_ code: Int, _ message: String, _ status: Int = 200) -> (Int, Data) {
            json(#"{"result":false,"errors":[{"time":1,"code":\#(code),"message":"\#(message)"}]}"#, status)
        }
        if r.path == "/cikti/0.png" { return (200, output) }
        if r.path == "/v1/Tool/Detail" {
            return json(#"{"result":true,"errors":[],"tool":[{"dynamicprice":[{"inputs":{"resolution":"1K"},"price":0.08,"priceMethod":"per-output-file"},{"inputs":{"resolution":"1k"},"price":"0.05","priceInput":0.01,"priceMethod":"per-run"}],"discount":10}]}"#)
        }
        let nonce = r.headers["x-nonce"] ?? ""
        let good = WiroKeys(key: "wiro-dogru-key", secret: signed ? "gizli-secret" : "").headers(nonce: nonce)
        guard r.headers["x-api-key"] == good["x-api-key"], r.headers["x-signature"] == good["x-signature"] else {
            return bad(0, "Project authorization is not founded.", 401)
        }
        switch r.path {
        case "/v1/Wallet/List": return json(#"{"result":true,"errors":[]}"#)
        case let p where p.hasPrefix("/v1/Run/"):
            if let runError { return json(runError) }
            return json(#"{"errors":[],"taskid":"2221","socketaccesstoken":"x","result":true}"#)
        case "/v1/Task/Detail":
            let status = steps[min(asked, steps.count - 1)]
            asked += 1
            let done = status == "task_postprocess_end"
            let cost = asked >= costAfter ? "\"0.067000000000\"" : "null"
            let files = done && pexit == "0" ? #"[{"name":"0.png","url":"\#(root)/cikti/0.png"}]"# : "[]"
            return json(#"{"total":"1","errors":[],"result":true,"tasklist":[{"id":"2221","status":"\#(status)","pexit":"\#(pexit)","debugerror":"blocked by policy","elapsedseconds":"6.0000","chargedcost":\#(cost),"outputs":\#(files)}]}"#)
        case "/v1/Task/Cancel", "/v1/Task/Kill":
            steps = ["task_cancel"]
            return json(#"{"errors":[],"tasklist":[],"result":true}"#)
        default: return bad(1, "yok", 404)
        }
    }
}

private let good = WiroKeys(key: "wiro-dogru-key", secret: "gizli-secret")

@Suite(.serialized) struct ImageTests {
    private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)") }

    private func ready(_ server: FakeWiro, folder: URL? = nil, keys: WiroKeys? = good) async throws -> ImageStore {
        let account = WiroAccount(api: server.api)
        if let keys { try await account.save(keys, for: nil) }
        let s = ImageStore(folder: folder, account: account, settings: AppSettings())
        s.pause = .milliseconds(20)
        return s
    }

    @Test func signsRequestsLikeTheDocs() {
        // openssl ile hesaplandı: HMAC-SHA256("wiro-dogru-key", "gizli-secret-" + "12345678")
        let h = WiroKeys(key: "wiro-dogru-key", secret: "gizli-secret-").headers(nonce: "12345678")
        #expect(h == ["x-api-key": "wiro-dogru-key", "x-nonce": "12345678", "x-signature": "7e97127e2211c067e97036eb976a2bf9a896d32da278ab6cf0422edfaaa5adcf"])
        #expect(WiroKeys(key: "yalniz-anahtar").headers() == ["x-api-key": "yalniz-anahtar"])
        #expect(WiroKeys(stored: good.stored) == good)
        #expect(WiroKeys(stored: WiroKeys(key: "yalniz-anahtar").stored) == WiroKeys(key: "yalniz-anahtar"))
        #expect(!WiroKeys(key: "bir iki \"üç\"").isPlausible && good.isPlausible)
    }

    @Test func keepsASharedKeyAndProfileKeys() async throws {
        let server = try await FakeWiro(), vault = MemoryVault(), a = WiroAccount(vault: vault, api: server.api), profile = UUID()
        try await a.test(good)
        await #expect(throws: WiroError(.key, "API anahtarı ya da secret geçersiz.")) { try await a.test(WiroKeys(key: "wiro-dogru-key", secret: "yanlis-secret")) }
        try await a.save(good, for: nil)
        #expect(a.keys(for: profile) == good && a.ownKeys(for: profile) == nil)
        let own = WiroKeys(key: "profil-anahtari", secret: "profil-secret")
        try await a.save(own, for: profile)

        let b = WiroAccount(vault: vault, api: server.api)
        #expect(!b.isLoaded(for: profile))
        await b.load(for: profile)
        #expect(b.isLoaded(for: profile) && b.keys(for: profile) == own && b.keys(for: nil) == good)
        await b.remove(for: profile)
        #expect(b.keys(for: profile) == good)
    }

    @Test func estimatesThePriceBeforeAndReadsTheChargeAfter() async throws {
        let server = try await FakeWiro(), s = try await ready(server)
        #expect(s.estimate == 0.067)                 // liste fiyatı
        await s.account.loadPrices(for: nil)
        #expect(abs(s.estimate! - 0.072) < 1e-9)     // güncel fiyat, %10 indirimli
        s.model = .seedream
        await s.add([picture(20, 20), picture(20, 20)])
        #expect(s.sentInputs.count == 1 && abs(s.estimate! - 0.054) < 1e-9)
        s.set(ImageModel.seedream.options[0], "2k")
        #expect(s.estimate == nil)                   // listede olmayan ayar uydurulmaz
        #expect(ImagePrice.text(0.067) == "$0,067" && ImagePrice.text(0.1) == "$0,10" && ImagePrice.text(0) == "$0")
    }

    @Test func editsAPictureAndKeepsBothVersions() async throws {
        let server = try await FakeWiro(), dir = folder(), s = try await ready(server, folder: dir)
        await s.add([picture(80, 60), picture(30, 30)])
        s.prompt = "  Arka planı gece yap  "
        s.set(ImageModel.nanoBanana.options[0], "2K")
        s.generate()
        #expect(!s.canGenerate && s.jobs.count == 1)
        s.generate()                                 // çift tıklama ikinci kez ücret almaz
        try await eventually("sonuç") { s.selected?.state == .finished && s.selected?.cost != nil }

        let run = try #require(server.bodies("/v1/Run/google/nano-banana-2").first)
        #expect(server.bodies("/v1/Run/google/nano-banana-2").count == 1)
        #expect(run.components(separatedBy: "name=\"inputImage\"; filename=").count == 3)
        #expect(run.contains("name=\"prompt\"\r\n\r\nArka planı gece yap\r\n") && run.contains("name=\"resolution\"\r\n\r\n2K\r\n"))
        #expect(run.contains("name=\"safetySetting\"\r\n\r\nOFF\r\n") && run.contains("name=\"aspectRatio\"\r\n\r\n\r\n"))
        #expect(server.requests.first { $0.path == "/cikti/0.png" }?.headers["x-api-key"] == nil)

        let job = try #require(s.selected)
        #expect(job.cost == 0.067 && s.spent == 0.067 && job.seconds == 6)
        #expect(s.data(job.outputs[0]) == server.output && job.inputs.count == 2)
        #expect(ImageStore.fileName(job, job.outputs[0]) == "Arka planı gece yap.png")

        // Yeniden açılınca geçmiş durur; silinince dosyalar da gider.
        let again = ImageStore(folder: dir, account: s.account, settings: s.settings)
        again.load()
        #expect(again.jobs == s.jobs && again.selectedID == job.id)
        // Panel yeniden açılınca boş gelir, iş listede kalır.
        again.prompt = "gönderilmemiş"
        again.startFresh()
        #expect(again.selectedID == nil && again.prompt == "gönderilmemiş" && again.jobs == s.jobs)
        await again.edit(job, output: 0)
        #expect(again.inputs.count == 1 && again.prompt.isEmpty)
        await again.reuse(job)
        #expect(again.inputs.count == 2 && again.prompt == "Arka planı gece yap" && again.values["resolution"] == "2K")
        again.delete(job.id)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["liste.json"])
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func generatesFromTextWithSeedreamSettings() async throws {
        let server = try await FakeWiro(), s = try await ready(server)
        server.signed = false
        try await s.account.save(WiroKeys(key: "wiro-dogru-key"), for: nil)
        s.model = .seedream
        s.set(ImageModel.seedream.options[2], "transparent")
        s.prompt = "Çıkartma"
        s.generate()
        try await eventually("sonuç") { s.selected?.state == .finished }
        let sent = try JSONDecoder().decode([String: String].self, from: Data(server.bodies("/v1/Run/bytedance/seedream-5-5")[0].utf8))
        #expect(sent == ["prompt": "Çıkartma", "resolution": "1k", "aspectRatio": "auto", "background": "transparent", "outputFormat": "jpeg", "watermark": "false"])
        #expect(server.requests.allSatisfy { $0.headers["x-signature"] == nil })
        s.model = .nanoBanana
        #expect(s.hasStandardOptions)                // her modelin ayarı ayrıdır
    }

    @Test func explainsProblems() async throws {
        let server = try await FakeWiro(), s = try await ready(server)
        s.prompt = "x"
        server.runError = #"{"result":false,"errors":[{"code":97,"message":"Insufficient balance"}]}"#
        s.generate()
        try await eventually("bakiye") { s.selected?.state == .failed }
        #expect(s.selected?.error?.contains("bakiye yetersiz") == true && !s.canFetchAgain(s.selected!))

        server.runError = nil
        server.pexit = "1"
        s.generate()
        try await eventually("model hatası") { s.jobs.count == 2 && s.selected?.state == .failed }
        #expect(s.selected?.error == "Model görsel üretemedi: blocked by policy")

        let none = try await ready(server, keys: nil)
        none.prompt = "x"
        none.generate()
        try await eventually("anahtar") { none.selected?.state == .failed }
        #expect(none.selected?.error?.contains("API anahtarını gir") == true)

        await s.add([Data("görsel değil".utf8)])
        #expect(s.inputs.isEmpty && s.warning != nil)
    }

    @Test func stopsAJob() async throws {
        let server = try await FakeWiro(), s = try await ready(server)
        server.steps = ["task_start"]
        s.prompt = "x"
        s.generate()
        try await eventually("çalışıyor") { s.selected?.state == .running }
        await s.stop(s.selectedID!)
        try await eventually("durdu") { s.selected?.state == .stopped }
        #expect(server.bodies("/v1/Task/Kill").count == 1)
    }

    @Test func finishesJobsLeftFromTheLastRun() async throws {
        let server = try await FakeWiro(), dir = folder(), first = try await ready(server, folder: dir)
        server.steps = ["task_start"]
        first.prompt = "x"
        first.generate()
        try await eventually("çalışıyor") { first.selected?.state == .running }
        first.close()
        server.steps = ["task_postprocess_end"]
        let second = try await ready(server, folder: dir)
        second.load()
        try await eventually("sonuç") { second.selected?.state == .finished }
        #expect(server.requests.count { $0.path.hasPrefix("/v1/Run/") } == 1)      // yeniden üretilmez
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func removesHiddenDataAndShrinksBigPictures() async throws {
        let rep = NSBitmapImageRep(data: picture(5000, 2500, type: .jpeg))!
        let tagged = NSMutableData()
        let d = CGImageDestinationCreateWithData(tagged, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, rep.cgImage!, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 41.0, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
        #expect(CGImageDestinationFinalize(d))
        func gps(_ data: Data) -> Bool {
            let p = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil) as! [CFString: Any]
            return p[kCGImagePropertyGPSDictionary] != nil
        }
        #expect(gps(tagged as Data))
        let f = try #require(await ImageFiles.prepare(tagged as Data))
        #expect(f.type == "image/jpeg" && !gps(f.data) && ImageFiles.size(f.data) == "4096 × 2048")
        #expect(await ImageFiles.prepare(picture(40, 20))?.type == "image/png")
    }

    @Test func panelsShareOnePlaceAndDownloadsAreListed() async throws {
        let b = Browser()
        b.showsChat = true
        b.showsImages = true
        #expect(!b.showsChat)
        b.showsChat = true
        #expect(!b.showsImages)

        let dir = folder()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        b.settings.values.downloadFolder = dir.path
        b.save(picture(8, 8), as: "kedi.png")
        try await eventually("indirildi") { b.notices.first?.record.state == .finished }
        #expect(b.downloads.items.count == 1 && FileManager.default.fileExists(atPath: dir.appending(path: "kedi.png").path))
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func optionsFollowTheModelSchema() {
        let n = ImageModel.nanoBanana, s = ImageModel.seedream
        #expect(n.options.map(\.id) == ["resolution", "aspectRatio", "safetySetting"] && n.options[1].choices.count == 15)
        #expect(s.options.map(\.id) == ["resolution", "aspectRatio", "background", "outputFormat", "watermark"] && s.options[1].choices.count == 12)
        #expect(n.values(["resolution": "8K", "olmayan": "1"]) == ["resolution": "1K", "aspectRatio": "", "safetySetting": "OFF"])
        #expect(n.outputSize(["resolution": "2K", "aspectRatio": "16:9"]) == "2752 × 1536" && n.outputSize(n.values(nil)) == nil)
        #expect(ImageModel.all.allSatisfy { m in m.options.allSatisfy { o in o.choices.contains { $0.value == o.standard } } })
        #expect(InternalPage(URL(string: "wox://gorsel")) == .images)
    }

    @Test func everyPageHasARealSymbol() {
        for name in InternalPage.allCases.map(\.symbol) + SettingsPage.allCases.map(\.symbol) + ["sparkles", "photo.badge.plus", "wand.and.sparkles"] {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }

    /// macOS 27, açıkça istenmeyen menü simgelerini gizler; alt menüler dahil hepsi görünmeli.
    @Test func menusShowTheirIcons() throws {
        guard #available(macOS 27, *) else { return }
        let m = ProfileManager(root: FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)"), vault: MemoryVault(), wiroVault: MemoryVault()), b = Browser(settings: m.settings)
        b.open(bookmark: URL(string: "https://example.com")!)
        var count = 0
        func check(_ menu: NSMenu, _ path: String) {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            for i in menu.items where !i.isSeparatorItem {
                count += 1
                #expect(i.image != nil && i.preferredImageVisibility == .visible, "\(path) › \(i.title)")
                if let s = i.submenu { check(s, "\(path) › \(i.title)") }
            }
        }
        // Dıştaki menü, sayfadaki gibi `IconMenu` ile kurulur.
        let all = NSHostingMenu(rootView: IconMenu("Hepsi", systemImage: "star") {
            PageToolsMenuItems(browser: b, manager: m)
            DeveloperMenuItems(browser: b)
            MainMenuItems(browser: b, manager: m)
            ProfileMenuItems(manager: m, checked: m.profiles[0].id)
        }.labelStyle(.titleAndIcon).environment(b).environment(m))
        check(all, "")
        check(TabMenu.make(for: b.active, in: b, m), "Sekme")
        #expect(MainMenuButton.menu(b, m).items.filter { $0.view != nil }.map(\.title) == [MainMenuButton.zoomTitle])
        #expect(count > 60)
    }

    /// Yanlış yazılmış bir simge adı derlenir ama boş görünür.
    @Test func everyMenuIconExists() throws {
        let dir = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/WoxBrowser").standardizedFileURL
        var names = Set(SiteEnvironment.allCases.map(\.symbol) + (1...8).map { "\($0).square" })
        for f in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where f.pathExtension == "swift" {
            for m in try String(contentsOf: f, encoding: .utf8).matches(of: /systemImage: (?:"([^"\\]+)"|\([^"()]*"([^"\\]+)" : "([^"\\]+)"\))/) {
                names.formUnion([m.1, m.2, m.3].compactMap { $0.map(String.init) })
            }
        }
        #expect(names.count > 50)
        for n in names { #expect(NSImage(systemSymbolName: n, accessibilityDescription: nil) != nil, "\(n)") }
    }
}
