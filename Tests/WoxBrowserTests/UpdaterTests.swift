import AppKit
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct UpdaterTests {
    @Test func versions() {
        func v(_ s: String) -> AppVersion { AppVersion(s)! }
        #expect(v("1.10.0") > v("1.9.9") && v("v2.0") == v("2.0.0") && !(v("1.0") < v("1.0.0")) && v("1.0.1") > v("1.0") && v("v1.2.3").description == "1.2.3")
        #expect(AppVersion("") == nil && AppVersion("1.x") == nil && AppVersion("1.0-beta") == nil && AppVersion("1..2") == nil)
    }

    private func reply(_ tag: String, _ dmg: URL, _ digest: String?) -> Data {
        let d = digest.map { "\"sha256:\($0)\"" } ?? "null"
        return Data("""
        {"tag_name":"\(tag)","body":"## Yeni\\n- **Bir** şey\\n<!-- kurulum -->\\n## Kurulum\\nx","html_url":"https://example.com/r",
         "assets":[{"name":"not.txt","size":1,"digest":null,"browser_download_url":"https://example.com/n"},
                   {"name":"WoxBrowser.dmg","size":10,"digest":\(d),"browser_download_url":"\(dmg.absoluteString)"}]}
        """.utf8)
    }

    @Test func readsRelease() throws {
        let u = URL(string: "https://example.com/a.dmg")!, hash = String(repeating: "a", count: 64)
        let r = try AppRelease.parse(reply("v1.2.0", u, hash))
        #expect(r.version.description == "1.2.0" && r.file == u && r.digest == hash)
        #expect(ReleaseNotes.lines(r.notes) == [.title("Yeni"), .item("**Bir** şey")])
        for bad in [reply("v1.2.0", u, nil), reply("v1.2.0", u, "abc"), reply("son", u, hash), Data("{}".utf8)] {
            #expect(throws: (any Error).self) { try AppRelease.parse(bad) }
        }
    }

    /// Ana iş parçacığını tutmaz; öbür testlerin sayfaları yüklenmeye devam eder.
    @concurrent nonisolated private func sh(_ path: String, _ args: [String]) async throws {
        let p = Process(); p.executableURL = URL(filePath: path); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            p.terminationHandler = { _ in c.resume() }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume(throwing: error) }
        }
        #expect(p.terminationStatus == 0, "\(args)")
    }

    /// İmzalı, küçük bir sahte uygulama.
    private func makeApp(_ url: URL, _ version: String, id: String = "local.wox-sahte") async throws {
        let bin = url.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: bin.appending(path: "x"))
        NSDictionary(dictionary: ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "x", "CFBundlePackageType": "APPL"])
            .write(to: url.appending(path: "Contents/Info.plist"), atomically: true)
        try await sh("/usr/bin/codesign", ["--force", "--sign", "-", url.path])
    }

    private func version(_ app: URL) -> String? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    /// Gerçek bir DMG ile baştan sona: bul, indir, doğrula, değiştir. Bozuk dosyalar eskisine dokunmamalı.
    @Test func installs() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "wox-g-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = dir.appending(path: "Kurulu/WoxBrowser.app")
        try await makeApp(app, "1.0.0")
        func dmg(_ name: String, _ version: String, id: String = "local.wox-sahte") async throws -> (URL, String) {
            try await makeApp(dir.appending(path: "\(name)/WoxBrowser.app"), version, id: id)
            let file = dir.appending(path: "\(name).dmg")
            try await sh("/usr/bin/hdiutil", ["create", "-quiet", "-srcfolder", dir.appending(path: name).path, "-format", "UDZO", file.path])
            return (file, try await Updater.sha256(of: file))
        }
        let good = try await dmg("iyi", "1.1.0"), other = try await dmg("baska", "1.1.0", id: "local.baska"), old = try await dmg("eski", "1.0.5")
        let settings = AppSettings()
        func attempt(_ file: URL, _ hash: String, _ requirement: String = "identifier \"local.wox-sahte\"") async throws -> Updater {
            let feed = dir.appending(path: "\(UUID().uuidString).json")
            try reply("v1.1.0", file, hash).write(to: feed)
            let u = Updater(settings: settings, feed: feed, app: app, bundleID: "local.wox-sahte", current: "1.0.0", requirement: requirement)
            #expect(await u.checkAtLaunch())
            u.install(then: {})
            try await eventually("bitti", timeout: .seconds(30)) { !u.isBusy }
            return u
        }
        for (file, hash) in [(good.0, String(repeating: "0", count: 64)), other, old, (dir.appending(path: "yok.dmg"), good.1)] {
            let u = try await attempt(file, hash)
            guard case .failed = u.phase else { Issue.record("kurulmamalıydı: \(file.lastPathComponent) \(u.phase)"); continue }
            #expect(version(app) == "1.0.0")
        }
        // Her şeyi doğru ama imzası bizim değil.
        let foreign = try await attempt(good.0, good.1, Updater.requirement)
        guard case .failed(let why) = foreign.phase else { Issue.record("yabancı imza kuruldu"); return }
        #expect(why.contains("imzası") && version(app) == "1.0.0")
        let u = try await attempt(good.0, good.1)
        #expect(u.phase == .installed && version(app) == "1.1.0")
        #expect(try FileManager.default.contentsOfDirectory(atPath: app.deletingLastPathComponent().path) == ["WoxBrowser.app"])
    }

    @Test func skippingAndSettings() async throws {
        let dir = try Site([:])["x"].deletingLastPathComponent(), feed = dir.appending(path: "f.json"), hash = String(repeating: "a", count: 64)
        try reply("v2.0.0", URL(string: "https://example.com/a.dmg")!, hash).write(to: feed)
        let s = AppSettings(), app = URL(filePath: "/x/WoxBrowser.app")
        func make(_ current: String) -> Updater { Updater(settings: s, feed: feed, app: app, bundleID: "a", current: current) }
        let u = make("1.0.0")
        #expect(await u.checkAtLaunch())
        u.skip()
        #expect(s.values.skippedVersion == "2.0.0" && u.phase == .idle)
        let again = make("1.0.0")
        #expect(await !again.checkAtLaunch())
        #expect(again.phase == .available)           // Hakkında penceresi yine de gösterir
        try reply("v2.0.1", URL(string: "https://example.com/a.dmg")!, hash).write(to: feed)
        #expect(await make("1.0.0").checkAtLaunch())  // atlanandan sonraki sürüm sorulur
        let latest = make("2.0.1"); #expect(await !latest.checkAtLaunch()); #expect(latest.phase == .upToDate)
        s.values.checksForUpdates = false
        #expect(await !make("1.0.0").checkAtLaunch())
        // Geliştirirken (paket dışında) sorulmaz; bağlantı hatası açılışta sessizdir.
        s.values.checksForUpdates = true
        #expect(await !Updater(settings: s, feed: feed, app: dir, bundleID: "a", current: "1").checkAtLaunch())
        let broken = Updater(settings: s, feed: dir.appending(path: "yok.json"), app: app, bundleID: "a", current: "1")
        #expect(await !broken.checkAtLaunch()); #expect(broken.phase == .idle)
        await broken.check(); if case .failed = broken.phase {} else { Issue.record("hata gösterilmeli") }
    }
}
