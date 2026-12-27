import AppKit
import AVFoundation
import Testing
@testable import WoxBrowser

@Suite(.serialized, .timeLimit(.minutes(1))) struct WindowTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)")

    private func areas(_ v: NSView?) -> [TabMouseArea.Area] {
        guard let v else { return [] }
        return (v as? TabMouseArea.Area).map { [$0] } ?? v.subviews.flatMap { areas($0) }.sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    /// Geçici profil gerçek site verisine dokunmaz.
    private func start(_ m: ProfileManager) -> (Browser, NSWindow) {
        let before = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        m.openWindow(m.addTemporary().id)
        return (m.current!, NSApp.windows.first { !before.contains(ObjectIdentifier($0)) && m.isBrowserWindow($0) }!)
    }

    /// Dışarıdan gelen bağlantı: boş sekmeyi kullanır, doluysa yeni sekme açar, geçici pencereye gitmez.
    @Test func opensLinksFromOtherApps() async throws {
        let site = try Site(["a.html": "<title>A</title>", "b.html": "<title>B</title>"]), m = ProfileManager(root: root)
        m.openFromOutside([URL(string: "javascript:alert(1)")!, URL(string: "wox://sifreler")!])
        #expect(m.openBrowsers.isEmpty)                          // yalnızca web ve dosya
        let (secret, _) = start(m)
        m.openFromOutside([site["a.html"]])
        let b = try #require(m.current)
        #expect(b !== secret && !b.isTemporary && b.tabs.count == 1 && secret.active.url == nil)
        m.openFromOutside([site["b.html"]])
        #expect(b.tabs.map(\.url) == [site["a.html"], site["b.html"]] && b.active === b.tabs[1])
        try await eventually("yüklendi") { b.active.title == "B" }
        m.closeCurrentWindow()
    }

    @Test func reopensTabsAndWindowsFromTheMenu() async throws {
        let site = try Site(["a.html": "<title>A</title>", "b.html": "<title>B</title>"]), m = ProfileManager(root: root, vault: MemoryVault(), wiroVault: MemoryVault())
        m.openFromOutside([site["a.html"], site["b.html"]])
        let b = try #require(m.current)
        b.close(b.active)
        m.reopenClosed()
        #expect(b.tabs.map(\.url) == [site["a.html"], site["b.html"]])

        // Başka pencerede kapanan da aynı listededir; kapanan pencere kendi penceresinde döner.
        let w = try #require(m.detach(b.active, from: b)), frame = w.frame
        #expect(m.current !== b && m.current?.closed === b.closed)
        w.close()
        #expect(m.openBrowsers.count == 1)
        m.reopenClosed()
        #expect(m.openBrowsers.count == 2 && m.current !== b && m.current?.tabs.map(\.url) == [site["b.html"]] && b.closed.isEmpty)
        #expect(NSApp.windows.contains { m.isBrowserWindow($0) && $0.isVisible && $0.frame == frame })
        try await eventually("yüklendi") { m.current?.active.title == "B" }
        m.reopenClosed()                                         // açılacak bir şey kalmadı
        #expect(m.openBrowsers.count == 2)
        for _ in 0..<2 { m.closeCurrentWindow() }
    }

    @Test func detachKeepsPageAliveAndMergesBack() async throws {
        let site = try Site(["a.html": "<title>A</title>", "b.html": "<title>B</title>"])
        let m = ProfileManager(root: root), (b, w) = start(m)
        b.active.load(site["a.html"])
        let t = b.newTab(url: site["b.html"])
        try await eventually("yüklendi") { t.title == "B" && b.tabs[0].title == "A" }
        _ = try await t.webView!.evaluateJavaScript("window.iz = 42")
        let page = t.webView!

        let new = try #require(m.detach(t, from: b)), other = m.current!
        #expect(other !== b && other.tabs.map(\.id) == [t.id] && b.tabs.map(\.title) == ["A"] && t.browser === other)
        #expect(other.bookmarks === b.bookmarks && other.configuration === b.configuration && m.openBrowsers.count == 2 && m.currentID == m.openBrowsers[0].profile.id)
        try await eventually("sayfa yeni pencerede") { page.window === new && page.frame.height > 300 }
        #expect(try await page.evaluateJavaScript("window.iz") as? Int == 42)
        #expect(m.detach(t, from: other) == nil)                 // tek sekme ayrılmaz

        // Boşluğa bırakmak bir şey değiştirmez, eski pencerenin şeridine bırakmak birleştirir.
        m.dropped(new, at: NSPoint(x: -5000, y: -5000))
        m.dropped(new, at: NSPoint(x: w.frame.minX + 500, y: w.frame.midY), onto: w.windowNumber)
        #expect(m.openBrowsers.count == 2)
        w.orderFrontRegardless(); new.orderFrontRegardless()
        new.setFrameOrigin(NSPoint(x: w.frame.minX + 40, y: w.frame.minY))
        try await Task.sleep(for: .milliseconds(300))
        m.dropped(new, at: NSPoint(x: w.frame.minX + 500, y: w.frame.maxY - 15), onto: w.windowNumber)      // üstte başka uygulamanın penceresi olabilir
        try await eventually("birleşti") { m.openBrowsers.count == 1 && !new.isVisible }
        #expect(b.tabs.map(\.title) == ["A", "B"] && b.active === t && t.webView === page)
        #expect(try await page.evaluateJavaScript("window.iz") as? Int == 42)
        w.close()
        #expect(m.openBrowsers.isEmpty)
    }

    /// Gerçek fare yolu: sekmeyi şeritten aşağı çekmek pencere açar, yana çekmek açmaz.
    /// Kendi olay döngüsünü kullandığı için ayrı süreçte çalışır.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WOX_DIALOG"] != nil)) func draggingOutOpensWindow() async throws {
        let m = ProfileManager(root: root), (b, w) = start(m)
        let t0 = b.active, t1 = b.newTab()
        try await eventually("yerleşti") { w.layoutIfNeeded(); return areas(w.contentView).count == 2 && areas(w.contentView)[0].frame.width > 100 }
        let area = areas(w.contentView)[0], p = area.convert(NSPoint(x: 40, y: 10), to: nil)
        func e(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        area.mouseDown(with: e(.leftMouseDown, p.x, p.y))
        area.mouseDragged(with: e(.leftMouseDragged, p.x + 30, p.y - 15))
        #expect(m.openBrowsers.count == 1)
        NSApp.postEvent(e(.leftMouseUp, p.x, p.y - 200), atStart: false)
        area.mouseDragged(with: e(.leftMouseDragged, p.x + 30, p.y - 200))
        #expect(m.openBrowsers.count == 2 && b.tabs.map(\.id) == [t1.id] && m.current!.tabs.map(\.id) == [t0.id])
        let new = m.current!
        try await eventually("eski pencere yeniden taşınabilir") { w.isMovable }
        m.show(b); m.closeCurrentWindow()
        try await eventually("öbür pencere kaldı") { m.openBrowsers.count == 1 && m.openBrowsers[0].browser === new && m.current === new }
        m.closeCurrentWindow()
        try await eventually("kapandı") { m.openBrowsers.isEmpty }
    }

    /// Ayrılan pencereler kapatıp açınca geri gelir; ana pencere kapanınca kalan onun yerine geçer.
    @Test func extraWindowsAreRestored() async throws {
        try await checkRestoring()
        let last = ProfileManager(root: root)
        for p in last.profiles where p.id != Profile.firstID { await last.delete(p.id) }
        try await eventually("depo kaldırıldı") { await last.removeLeftoverStores(); return last.toRemove.isEmpty }
    }

    private func checkRestoring() async throws {
        let m = ProfileManager(root: root)
        let id = m.add(name: "Deneme").id
        m.openWindow(id)
        let b = m.current!
        let t = b.newTab()
        t.load(try Site(["b.html": "<title>B</title>"])["b.html"])
        try await eventually("yüklendi") { t.title == "B" }
        m.detach(t, from: b)
        m.saveSessions()

        let r = ProfileManager(root: root)
        r.openInitialWindows()
        #expect(r.openBrowsers.map { $0.browser.tabs.count } == [1, 1] && r.openBrowsers[1].browser.active.title == "B")
        let kept = r.openBrowsers[1].browser
        r.show(r.openBrowsers[0].browser)
        try await eventually("ana pencere önde") { r.current !== kept }
        r.closeCurrentWindow()
        try await eventually("kaldı") { r.openBrowsers.count == 1 }
        r.saveSessions()
        #expect(r.openBrowsers[0].browser === kept)
        let folder = root.appending(path: "profiller/\(id.uuidString)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "pencereler").path).isEmpty)
        #expect(JSONFile<Session>(url: folder.appending(path: "oturum.json")).load()?.tabs.map(\.title) == ["B"])
        for x in [m, r] { while let c = x.current { x.show(c); x.closeCurrentWindow(); try await Task.sleep(for: .milliseconds(50)) } }
    }

    /// Apple izni yokken siteler passkey önermemeli; çerçevelerde de.
    @Test func passkeysAreHiddenWithoutPermission() async throws {
        #expect(!Passkeys.isAllowed)
        let site = try Site(["a.html": "<script>document.title = 'S-' + typeof PublicKeyCredential + '-' + ('PublicKeyCredential' in window)</script>"])
        let b = Browser()
        b.active.load(site["a.html"])
        try await eventually("gizli") { b.active.title == "S-undefined-false" }
    }

    @Test func pictureInPicture() async throws {
        let site = try Site(["v.html": "<title>V</title><video src=v.mp4 width=600 loop muted autoplay controls></video>", "bos.html": "<title>Boş</title>"])
        try await makeVideo(site["v.mp4"])
        let b = Browser(), w = host(b)
        defer { w.close() }
        b.active.load(site["bos.html"])
        try await eventually("boş") { b.active.title == "Boş" }
        b.togglePictureInPicture()
        try await eventually("uyarı") { b.message != nil }
        b.message = nil
        b.active.load(site["v.html"])
        w.orderFrontRegardless()
        let web = b.active.webView!
        func mode() async -> String? { try? await web.evaluateJavaScript("document.querySelector('video')?.webkitPresentationMode") as? String }
        try await eventually("video hazır") { try await web.evaluateJavaScript("(document.querySelector('video')?.videoWidth ?? 0) > 0") as? Bool == true }
        #expect(try await web.evaluateJavaScript("document.querySelector('video').webkitSupportsPresentationMode('picture-in-picture')") as? Bool == true)
        b.togglePictureInPicture()
        try await eventually("küçük pencerede") { await mode() == "picture-in-picture" }
        #expect(b.message == nil)
        // Başka sekmeye geçince küçük pencere kalır ve sekme uyutulmaz.
        let tab = b.active
        b.newTab()
        tab.lastUsed = .distantPast
        try await Task.sleep(for: .seconds(1))
        await tab.sleepIfIdle()
        #expect(await mode() == "picture-in-picture" && !tab.isSleeping)
        b.select(tab)
        b.togglePictureInPicture()
        try await eventually("sayfaya döndü") { await mode() == "inline" }
    }

    private func makeVideo(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<60 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, nil, &buffer)
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 15))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }
}
