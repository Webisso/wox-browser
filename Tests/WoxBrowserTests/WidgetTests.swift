import AppKit
import SwiftUI
import Testing
@testable import WoxBrowser

@Suite struct WidgetTests {
    static func table(_ date: String, usd: Double, eur: Double) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?><Tarih_Date Tarih="\(date)" Date="x" Bulten_No="1">
        <Currency Kod="USD"><Unit>1</Unit><Isim>ABD DOLARI</Isim><ForexBuying>\(usd - 0.1)</ForexBuying><ForexSelling>\(usd)</ForexSelling><BanknoteSelling>99</BanknoteSelling></Currency>
        <Currency Kod="EUR"><Unit>1</Unit><ForexBuying>\(eur - 0.1)</ForexBuying><ForexSelling>\(eur)</ForexSelling></Currency>
        <Currency Kod="JPY"><Unit>100</Unit><ForexBuying>30</ForexBuying><ForexSelling>32</ForexSelling></Currency>
        <Currency Kod="XDR"><Unit>1</Unit><ForexBuying>60</ForexBuying><ForexSelling></ForexSelling></Currency>
        </Tarih_Date>
        """.utf8)
    }

    static let forecast: Data = {
        // 25 Aralık 2026 00.00 (İstanbul)
        let start = 1_798_146_000, hours = (0..<144).map { start + $0 * 3600 }
        let d = (0..<6).map { start + $0 * 86400 }
        let json: [String: Any] = [
            "timezone": "Europe/Istanbul",
            "current": ["temperature_2m": 13.1, "apparent_temperature": 11.4, "relative_humidity_2m": 80, "wind_speed_10m": 13.5, "is_day": 1, "weather_code": 2],
            "hourly": ["time": hours, "temperature_2m": hours.indices.map { $0 == 3 ? NSNull() : 10 + Double($0 % 24) / 3 as Any }, "weather_code": hours.indices.map { [0, 2, 3, 61][$0 % 4] }, "is_day": hours.indices.map { (7...17).contains($0 % 24) ? 1 : 0 }],
            "daily": ["time": d, "weather_code": [2, 61, 3, 0, 71, 95], "temperature_2m_max": [15.2, 14, 12.6, 16, 9, 11], "temperature_2m_min": [7.7, 8, 4, 6, 1, 3],
                      "sunrise": d.map { $0 + 30000 }, "sunset": d.map { $0 + 64000 }],
        ]
        return try! JSONSerialization.data(withJSONObject: json)
    }()

    static let izmir = City(name: "İzmir", region: "Türkiye", latitude: 38.41273, longitude: 27.13838, timeZone: "Europe/Istanbul")

    final class Net {
        var asked: [URL] = []
        var isDown = false
        func load(_ url: URL) throws -> (Data, Int) {
            asked.append(url)
            if isDown { throw URLError(.notConnectedToInternet) }
            if url.host() == "api.open-meteo.com" { return (WidgetTests.forecast, 200) }
            let name = url.deletingPathExtension().lastPathComponent
            if name == "today" { return (WidgetTests.table("24.12.2026", usd: 51.5, eur: 60), 200) }
            // 22 Aralık tatil sayılsın.
            if name == "22122026" { return (Data(), 404) }
            let day = Double(name.prefix(2))!
            return (WidgetTests.table("\(name.prefix(2)).\(name.dropFirst(2).prefix(2)).\(name.suffix(4))", usd: 50 + day / 20, eur: 59), 200)
        }
    }

    private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "wox-\(UUID().uuidString)") }

    @Test func readsRates() throws {
        let t = try #require(RateTable.parse(Self.table("24.12.2026", usd: 50, eur: 60)))
        #expect(t.date == "24.12.2026")
        #expect(t.value("USD", in: "TRY") == 50)
        #expect(t.value("EUR", in: "USD") == 1.2)
        #expect(t.value("TRY", in: "USD") == 0.02)
        #expect(t.value("JPY", in: "TRY") == 0.32)      // 100 birimlik kur
        #expect(t.value("XDR", in: "TRY") == nil)       // satışı olmayan
        #expect(RateTable.parse(Data("<html>bakım</html>".utf8)) == nil)
        #expect(RateTable.parse(Data()) == nil)
    }

    @Test func keepsRecentDaysAndAsksRarely() async throws {
        let net = Net(), root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "w.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let now = Date(timeIntervalSince1970: 1_798_190_000)
        let d = WidgetData(file: file) { try net.load($0) }
        await d.refreshRates(now: now)
        #expect(d.tables.map(\.date) == ["15.12.2026", "16.12.2026", "17.12.2026", "18.12.2026", "21.12.2026", "23.12.2026", "24.12.2026"])
        #expect(net.asked.contains(URL(string: "https://www.tcmb.gov.tr/kurlar/202612/23122026.xml")!))
        let count = net.asked.count
        await d.refreshRates(now: now + 600)
        #expect(net.asked.count == count)
        await d.refreshRates(now: now + 3700)
        #expect(net.asked.count == count + 1)           // geçmiş yeniden indirilmez

        // Yeni açılışta internet yokken son kurlar durur.
        net.isDown = true
        let again = WidgetData(file: file) { try net.load($0) }
        #expect(again.latest?.date == "24.12.2026")
        await again.refreshRates(now: now + 9000)
        #expect(again.ratesFailed && again.latest != nil)
    }

    @Test func readsWeather() async throws {
        let net = Net(), d = WidgetData { try net.load($0) }, now = Date(timeIntervalSince1970: 1_798_190_000)
        await d.refreshWeather(Self.izmir, now: now)
        let w = try #require(d.weather[Self.izmir.id])
        #expect(w.temperature == 13.1 && w.isDay && w.days.count == 6 && w.hours.count == 143)
        #expect(net.asked[0].query()!.contains("latitude=38.41&"))      // konum yuvarlanır
        await d.refreshWeather(Self.izmir, now: now + 600)
        #expect(net.asked.count == 1)
        await d.refreshWeather(Self.izmir, now: now + 1900)
        #expect(net.asked.count == 2)
        #expect(throws: (any Error).self) { try Weather.parse(Data("{}".utf8)) }
    }

    @Test func timesAndNumbers() {
        var o = WidgetOptions()
        let d = Date(timeIntervalSince1970: 1_798_146_000)      // 00.00 İstanbul
        let zone = TimeZone(identifier: "Europe/Istanbul")!
        #expect(o.time(d, in: zone) == ("00", "00", "00", ""))
        o.is24Hour = false
        #expect(o.time(d, in: zone) == ("12", "00", "00", "ÖÖ"))
        #expect(o.time(d + 13 * 3600, in: zone) == ("01", "00", "00", "ÖS"))
        #expect(o.temperature(-0.4) == "0°")
        o.usesFahrenheit = true
        #expect(o.temperature(100) == "212°")
        for (text, value) in [("1.250,50", 1250.5), ("12.5", 12.5), ("1.000", 1000), ("0.125", 0.125), ("1 000", 1000), ("7,5", 7.5)] as [(String, Double)] {
            #expect(MoneyWidget.number(text) == value, "\(text)")
        }
        #expect(MoneyWidget.number("abc") == nil && MoneyWidget.number("") == nil)
        o.base = "USD"
        #expect(o.shownCurrencies == ["EUR", "GBP"])
        o.currencies = ["USD"]
        #expect(o.shownCurrencies == ["TRY"])
    }

    @Test func monthCells() {
        var o = WidgetOptions()
        let d = Date(timeIntervalSince1970: 1_798_190_000)      // Aralık 2026 salı başlar
        #expect(CalendarWidget.cells(d, o.calendar).prefix(3) == [nil, 1, 2])
        o.startsOnSunday = true
        #expect(CalendarWidget.cells(d, o.calendar).prefix(3) == [nil, nil, 1])
        #expect(CalendarWidget.cells(d, o.calendar).count == 33)
    }

    @Test func designSurvivesOldAndUnknown() throws {
        let old = try JSONDecoder().decode(StartDesign.self, from: Data(#"{"showsTitle":false,"cardSize":"large"}"#.utf8))
        #expect(old.widgets == [.clockDigital, .calendarDay] && !old.showsTitle && old.showsWidgets)
        let odd = try JSONDecoder().decode(StartDesign.self, from: Data(#"{"widgets":["gelecek","moneyList"],"widgetOptions":{"base":"EUR","city":5}}"#.utf8))
        #expect(odd.widgets == [.moneyList] && odd.widgetOptions.base == "EUR" && odd.widgetOptions.city == nil)
        var d = StartDesign()
        d.widgets = []
        d.widgetOptions.city = Self.izmir
        #expect(try JSONDecoder().decode(StartDesign.self, from: JSONEncoder().encode(d)) == d)
    }

    // MARK: Yer işaretleri

    @Test func exportComesBack() {
        let items: [Bookmark] = [.link("A & \"B\" <c>", URL(string: "https://a.com/?x=1&y=2")!),
                                 .folder("İş", [.link("Ş", URL(string: "https://b.com")!), .folder("Alt", [.link("C", URL(string: "https://c.com")!)])])]
        let back = BookmarkHTML.parse(BookmarkHTML.write(items)).items
        func plain(_ l: [Bookmark]) -> String { l.map { "\($0.title)|\($0.url?.absoluteString ?? "")(\(plain($0.children ?? [])))" }.joined(separator: ";") }
        #expect(plain(back) == plain(items))
    }

    @Test func chromeFileKeepsIconsAndSkipsKnown() throws {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        let png = try #require(FaviconStore.thumbnail(image.tiffRepresentation!)).base64EncodedString()
        let html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1><DL><p><DT><H3 ADD_DATE="1" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3><DL><p>
        <DT><A HREF="https://a.com/x" ADD_DATE="1" ICON="data:image/png;base64,\(png)">A</A>
        <DT><H3>K</H3><DL><p><DT><A HREF="https://b.com/">B</A></DL><p></DL><p>
        <DT><H3>Other</H3><DL><p><DT><A HREF="https://c.com/">C</A></DL><p></DL><p>
        """
        let r = BookmarkHTML.parse(html), b = Browser()
        #expect(r.items.map(\.title) == ["A", "K", "Other"] && Array(r.icons.keys) == ["a.com"])
        BookmarkImporter.add(r, to: b, replacing: false)
        #expect(b.bookmarks.items.count == 3 && b.favicons.image(for: URL(string: "https://a.com/y")) != nil)
        b.message = nil
        BookmarkImporter.add(r, to: b, replacing: false)
        #expect(b.bookmarks.items.count == 3 && b.message == "Yeni yer işareti yok. Zaten kayıtlı 3 adres atlandı.")
        #expect(BookmarksPage.search("b.com", in: b.bookmarks.items).map(\.path) == ["K"])
        #expect(BookmarksPage.tree(b.bookmarks.items).map(\.item.title) == ["K", "Other"])
        b.bookmarks.remove(Set(b.bookmarks.items.prefix(2).map(\.id)))
        #expect(b.bookmarks.items.map(\.title) == ["Other"])
    }

    /// Bu Mac'te Belgeler'de Chrome dosyası varsa onu da dener; yalnızca okur, içeriğini yazmaz.
    @Test func realExportIfPresent() throws {
        guard let path = ProcessInfo.processInfo.environment["WOX_BOOKMARKS"] else { return }
        let html = try String(contentsOfFile: path, encoding: .utf8), r = BookmarkHTML.parse(html)
        let links = html.components(separatedBy: "<A HREF=").count - 1
        #expect(r.linkCount + r.skipped == links && links > 0)
        let b = Browser()
        BookmarkImporter.add(r, to: b, replacing: false)
        let known = b.favicons
        let withIcon = r.icons.keys.count { known.image(for: URL(string: "https://\($0)/")) != nil }
        print("GERCEK dosya: \(links) baglanti, \(r.linkCount) alindi, \(BookmarksPage.tree(r.items).count) klasor, ikon \(withIcon)/\(r.icons.count)")
    }

    // MARK: Profil fotoğrafı

    @Test func profilePhotos() throws {
        #expect(Profile(id: UUID(), name: "ilk iş hesabı").initials == "İİ")
        #expect(Profile(id: UUID(), name: "Kişisel").initials == "K" && Profile(id: UUID(), name: " ").initials == "")
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let m = ProfileManager(root: root), id = m.profiles[0].id
        #expect(!m.setPhoto(Data("resim değil".utf8), for: id) && m.profiles[0].photo == nil)
        let wide = NSImage(size: NSSize(width: 400, height: 100), flipped: false) { NSColor.blue.setFill(); $0.fill(); return true }
        #expect(m.setPhoto(wide.tiffRepresentation, for: id))
        let first = try #require(m.profiles[0].photo), image = try #require(m.photo(of: m.profiles[0]))
        #expect(image.representations[0].pixelsWide == 256 && image.representations[0].pixelsHigh == 256)
        #expect(ProfileManager(root: root).profiles[0].photo == first)
        if let stock = ProfilePhoto.stock.first { #expect(m.setPhoto(try Data(contentsOf: stock), for: id)) }
        #expect(m.setPhoto(nil, for: id) && m.photo(of: m.profiles[0]) == nil)
        let left = try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "profiller/\(id.uuidString)").path)
        #expect(!left.contains { $0.hasPrefix("foto-") })
    }

    @Test func stockPhotoIsPickedByClick() async throws {
        guard ProfilePhoto.stock.count > 1 else { return }
        var picked: URL?
        let host = NSHostingView(rootView: StockPhotoPicker { picked = $0 })
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 330), styleMask: .borderless, backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = host
        defer { win.close() }
        win.orderFrontRegardless()
        // Soldan ikinci fotoğrafın ortası. Testler birlikte koşarken pencere geç çizilebilir; birkaç kez dener.
        for _ in 0..<20 where picked == nil {
            try await Task.sleep(for: .milliseconds(300))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                win.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 119, y: 330 - 46), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                try await Task.sleep(for: .milliseconds(60))
            }
        }
        #expect(picked != nil && ProfilePhoto.stock.contains(picked!))
    }

    // MARK: Sekme kısayolları

    @Test func numberKeysPickVisibleTabs() {
        let b = Browser()
        for _ in 0..<10 { b.newTab() }
        let all = b.tabs
        #expect(all.count == 11)
        b.selectTab(number: 3)
        #expect(b.active === all[2])
        b.selectTab(number: 8)
        #expect(b.active === all[7])
        b.selectTab(number: 9)
        #expect(b.active === all[10])
        for t in all.dropFirst(4) { b.close(t) }
        b.selectTab(number: 1)
        b.selectTab(number: 7)              // yok: yerinde kalır
        #expect(b.active === all[0])
    }

    // MARK: Görüntü

    /// `WOX_SNAP=klasör` verilirse ekranların resmini oraya yazar.
    @Test func snapshots() async throws {
        guard let out = ProcessInfo.processInfo.environment["WOX_SNAP"] else { return }
        let root = folder(), net = Net()
        defer { try? FileManager.default.removeItem(at: root) }
        let m = ProfileManager(root: root), b = Browser()
        m.settings.values.showsLocalServers = false
        let now = Date.now
        // Verileri elle doldur; internete çıkmaz.
        let d = WidgetData { try net.load($0) }
        await d.refreshRates(now: now)
        await d.refreshWeather(Self.izmir, now: now)
        var p = m.profiles[0]
        p.name = "İş Hesabı"; p.colorHex = "#1E3A5F"
        m.update(p)
        func shot<V: View>(_ v: V, _ w: CGFloat, _ h: CGFloat, dark: Bool, _ name: String) async throws {
            let host = NSHostingView(rootView: v.environment(m).environment(b).environment(\.locale, Locale(identifier: "tr")).frame(width: w, height: h))
            host.frame = NSRect(x: 0, y: 0, width: w, height: h)
            let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            win.contentView = host
            try await Task.sleep(for: .milliseconds(900))
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: out).appending(path: name + ".png"))
            win.close()
        }
        var o = WidgetOptions()
        o.city = Self.izmir
        for dark in [false, true] {
            let all = CenteredFlow { ForEach(WidgetKind.allCases) { WidgetCard(kind: $0, options: o, data: d) } }.padding(20).background(dark ? Color(hex: "#1E293B")! : Color(hex: "#F5F1E8")!)
            try await shot(all.environment(\.colorScheme, dark ? .dark : .light), 760, 1300, dark: dark, dark ? "widget-koyu" : "widget-acik")
        }
        if let stock = ProfilePhoto.stock.first { m.setPhoto(try Data(contentsOf: stock), for: p.id) }
        b.start.design.widgets = [.clockDigital, .calendarDay, .calendarYear]
        try await shot(StartPage(profile: m.profiles[0], start: b.start), 1100, 800, dark: false, "yeni-sekme")
        b.bookmarks.replaceAll(with: [.link("Örnek", URL(string: "https://ornek.com")!), .folder("İş", [.link("Site", URL(string: "https://a.com")!), .folder("Alt klasör", [.link("C", URL(string: "https://c.com")!)])])])
        try await shot(InternalPageView(page: .bookmarks, tab: b.active), 1100, 600, dark: false, "yer-isaretleri")
    }
}
