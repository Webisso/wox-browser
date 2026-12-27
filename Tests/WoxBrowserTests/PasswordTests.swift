import AppKit
import CryptoKit
import SwiftUI
import Testing
import WebKit
@testable import WoxBrowser

/// Şifre kasası, içe aktarma, giriş formlarını tanıma, kaydetmeyi sorma ve doldurma.
@Suite(.timeLimit(.minutes(1))) struct PasswordTests {
    // MARK: Kasa

    @Test func opensOnceUntilLocked() async throws {
        let key = MemoryKey(), lock = PasswordLock(key: key), store = PasswordStore(lock: lock)
        try store.set("gizli ğ\"1", site: "a.com", user: "ayse")
        try store.set("öbür", site: "b.com", user: "ayse")
        #expect(key.asked == 0 && store.revealed(store.items[0]) == nil)      // kaydetmek sormaz
        #expect(try await store.password(of: store.items[0]) == "gizli ğ\"1")
        #expect(try await store.password(of: store.items[1]) == "öbür")
        #expect(key.asked == 1 && lock.isOpen)
        lock.close()
        #expect(store.revealed(store.items[0]) == nil)
        // Aynı anda gelen iki istek tek soru sorar.
        async let x = store.password(of: store.items[0]), y = store.password(of: store.items[1])
        #expect(try await [x, y] == ["gizli ğ\"1", "öbür"] && key.asked == 2)
        lock.close()
        key.refuses = true
        await #expect(throws: PasswordProblem.self) { try await store.password(of: store.items[0]) }
        #expect(!lock.isOpen)
    }

    @Test func lockingWhileAskingCancels() async throws {
        let lock = PasswordLock(key: MemoryKey())
        let asking = Task { try await lock.open() }
        await Task.yield()
        lock.close()
        await #expect(throws: PasswordProblem.self) { try await asking.value }
        #expect(!lock.isOpen)
        try await lock.open()
        #expect(lock.isOpen)
    }

    @Test func fileHidesPasswordsAndResistsEdits() async throws {
        let file = try Site([:])["sifreler.json"], lock = PasswordLock(key: MemoryKey())
        let store = PasswordStore(file: file, lock: lock)
        try store.set("CokGizli42", site: "banka.com", user: "ayse")
        store.never = ["x.com"]
        var text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("banka.com") && !text.contains("CokGizli42") && !text.contains(Data("CokGizli42".utf8).base64EncodedString()))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        let again = PasswordStore(file: file, lock: lock)
        #expect(again.never == ["x.com"])
        #expect(try await again.password(of: again.items[0]) == "CokGizli42")
        // Dosyada site adını değiştirmek şifreyi başka siteye taşıyamaz.
        text = text.replacing("banka.com", with: "sahte.com")
        try Data(text.utf8).write(to: file)
        let forged = PasswordStore(file: file, lock: lock)
        #expect(forged.items[0].site == "sahte.com" && forged.revealed(forged.items[0]) == nil)
    }

    @Test func editing() async throws {
        let store = PasswordStore()
        try store.set("1", site: "a.com", user: "u")
        let id = store.items[0].id
        try store.set("2", site: "a.com", user: "u")
        #expect(store.items.count == 1 && store.items[0].id == id)
        #expect(try await store.password(of: store.items[0]) == "2")
        try store.replace(store.items[0], site: "b.com", user: "v", password: "3")
        #expect(store.items(for: "a.com").isEmpty && store.item("b.com", "v").flatMap(store.revealed) == "3")
        try store.delete([id])
        #expect(store.items.isEmpty)
    }

    /// Gerçek güvenlik çipi; onay istemeyen bölümü. Touch ID'li okuma elle denenir.
    @Test(.enabled(if: SecureEnclave.isAvailable && ProcessInfo.processInfo.environment["CI"] == nil)) func chip() throws {
        let file = try Site([:])["sifre-anahtari"]
        let first = try ChipKey(file: file).publicKey(), second = try ChipKey(file: file).publicKey()
        #expect(first.rawRepresentation == second.rawRepresentation)
        _ = try PasswordLock(key: ChipKey(file: file)).seal("a", context: Data())
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        // Mühür, çipteki anahtarla açılıyor.
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(), sealed = try SealedPassword(Data("ğ".utf8), for: key.publicKey, with: Data("s".utf8))
        var r = try HPKE.Recipient(privateKey: key, ciphersuite: SealedPassword.suite, info: SealedPassword.info, encapsulatedKey: sealed.key)
        #expect(try r.open(sealed.text, authenticating: Data("s".utf8)) == Data("ğ".utf8))
        // Bozuk anahtar dosyasının üzerine yazılmaz.
        try Data("bozuk".utf8).write(to: file)
        #expect(throws: PasswordProblem.self) { try ChipKey(file: file).publicKey() }
        #expect(try Data(contentsOf: file) == Data("bozuk".utf8))
    }

    @Test(arguments: [
        ("https://www.Ornek.com/giris?a=1", "ornek.com"), ("https://hesap.ornek.com", "hesap.ornek.com"), ("https://ornek.com:443/", "ornek.com"),
        ("https://ornek.com:8443/", "ornek.com:8443"), ("http://ornek.com/", nil), ("http://localhost:3000/a", "localhost:3000"),
        ("ornek.com", "ornek.com"), ("localhost:3000", "localhost:3000"), ("android://abc@com.app/", nil), ("ornek", nil), ("", nil), ("a b.com", nil),
        ("http://localhost.sahte.com/", nil), ("file:///a.html", nil),
    ] as [(String, String?)]) func siteKeys(typed: String, expected: String?) { #expect(PasswordSite.key(typed: typed) == expected) }

    // MARK: İçe aktarma

    @Test func csv() async throws {
        let chrome = "\u{FEFF}name,url,username,password,note\r\na.com,https://www.a.com/login,ayse,\"p,\"\"1\"\"\r\nx\",\r\n"
            + "b,https://b.com/,,q,\nuyg,android://h@com.x/,u,p,\nh,http://duz.com/,u,p,\n"
        let rows = try #require(PasswordCSV.parse(chrome))
        #expect(rows.count == 4 && rows[0] == .init(url: "https://www.a.com/login", user: "ayse", password: "p,\"1\"\r\nx"))
        let safari = try #require(PasswordCSV.parse("Title,URL,Username,Password,Notes,OTPAuth\nA,https://a.com/,ayse,yeni,,\n"))
        #expect(PasswordCSV.parse("ad,yaş\na,1\n") == nil && PasswordCSV.parse("") == nil)

        let store = PasswordStore()
        #expect(try store.add(rows) == .init(added: 2, known: 0, skipped: 2))
        #expect(try store.add(safari) == .init(added: 0, known: 1, skipped: 0))      // eldeki şifre korunur
        #expect(try await store.password(of: store.item("a.com", "ayse")!) == "p,\"1\"\r\nx")
    }

    @Test func clipboardClearsItself() async throws {
        let board = NSPasteboard(name: .init("wox-\(UUID().uuidString)")); defer { board.releaseGlobally() }
        PasswordClipboard.copy("gizli", to: board, clearAfter: .milliseconds(200))
        #expect(board.string(forType: .string) == "gizli")
        try await eventually("pano silindi") { board.string(forType: .string) == nil }
        PasswordClipboard.copy("gizli", to: board, clearAfter: .milliseconds(100))
        board.clearContents(); board.setString("benim", forType: .string)
        try await Task.sleep(for: .milliseconds(300))
        #expect(board.string(forType: .string) == "benim")
    }
}

/// Gerçek sayfalarda, gerçek tıklamalarla.
@Suite(.serialized, .timeLimit(.minutes(2))) struct PasswordPageTests {
    private static let form = """
        <title>giris</title><body style='margin:0'><form action='/ev.html'>
        <input id=u name=email style='position:absolute;left:50px;top:40px;width:200px;height:30px'>
        <input id=p type=password name=pw style='position:absolute;left:50px;top:100px;width:200px;height:30px'>
        <button id=b style='position:absolute;left:50px;top:160px;width:100px;height:30px'>Gir</button></form>
        """
    private static let site = [
        "giris.html": form, "ev.html": "<title>ev</title>Hoş geldin",
        "yanlis.html": form.replacing("/ev.html", with: "/yanlis.html"),
        "tek.html": form.replacing("<form action='/ev.html'>", with: "<form onsubmit='event.preventDefault();setTimeout(()=>{document.body.innerHTML=\"içerde\"},300)'>"),
        "adim1.html": "<title>giris</title><body style='margin:0'><form action='/adim2.html'><input id=u type=email name=identifier autocomplete=username style='position:absolute;left:50px;top:40px;width:200px;height:30px'><button id=b style='position:absolute;left:50px;top:160px;width:100px;height:30px'>İleri</button></form>",
        "adim2.html": "<title>giris</title><body style='margin:0'><form action='/ev.html'><input id=p type=password style='position:absolute;left:50px;top:100px;width:200px;height:30px'><button id=b style='position:absolute;left:50px;top:160px;width:100px;height:30px'>Gir</button></form>",
        "kayit.html": "<title>giris</title><body style='margin:0'><form action='/ev.html'><input id=u type=email><input id=e type=password name=eski><input id=p type=password name=yeni><input id=t type=password name=tekrar><button id=b style='position:absolute;left:50px;top:160px;width:100px;height:30px'>Değiştir</button></form>",
        "cerceve.html": "<title>giris</title><body style='margin:0'><iframe id=f src='http://localhost:18808/ic.html' style='border:0;width:600px;height:400px' onload='window.hazir=true'></iframe><script>onmessage=()=>setTimeout(()=>f.remove(),300)</script>",
        "ic.html": form.replacing("<form action='/ev.html'>", with: "<form onsubmit='event.preventDefault();parent.postMessage(1,\"*\")'>"),
        "kart.html": "<title>giris</title><body style='margin:0'><form action='/ev.html'><input id=u name=ad><input id=p type=password name=cvv autocomplete=cc-csc><button id=b style='position:absolute;left:50px;top:160px;width:100px;height:30px'>Öde</button></form>",
        "bulten.html": "<title>giris</title><body style='margin:0'><input id=u type=email name=email style='position:absolute;left:50px;top:40px;width:200px;height:30px'>",
    ]

    private struct Page {
        let browser: Browser, window: NSWindow, server: Server, key: MemoryKey
        var tab: WoxBrowser.Tab { browser.active }
        var store: PasswordStore { browser.passwords! }

        func open(_ path: String, title: String = "giris") async throws {
            tab.load(server[path])
            try await eventually("açıldı \(path)") { tab.webView?.isLoading == false && tab.webView?.title == title && tab.webView?.url?.path() == path }
        }
        func js(_ code: String) async throws -> Any? { try await tab.webView!.callAsyncJavaScript(code, contentWorld: .page) }
        func value(_ id: String) async throws -> String { try await js("return document.getElementById('\(id)').value") as? String ?? "?" }
        func type(_ text: String, _ id: String) async throws {
            _ = try await js("const e=document.getElementById('\(id)');e.focus();e.select();return document.execCommand('insertText',false,'\(text)')")
        }
        /// Sayfanın sol üstünden uzaklıkla gerçek fare tıklaması.
        func click(_ x: CGFloat, _ y: CGFloat) {
            let web = tab.webView!, p = web.convert(NSPoint(x: x, y: y), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { web.mouseDown(with: e) } else { web.mouseUp(with: e) }
            }
        }
        func press(_ code: UInt16, _ text: String = "\u{F701}") {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
                if type == .keyDown { tab.webView!.keyDown(with: e) } else { tab.webView!.keyUp(with: e) }
            }
        }
    }

    private func page(_ port: Int, passwords: PasswordStore? = nil, temporary: Bool = false) async throws -> Page {
        let key = MemoryKey(), store = passwords ?? PasswordStore(lock: PasswordLock(key: key))
        let b = Browser(isTemporary: temporary, passwords: store), w = host(b)
        return Page(browser: b, window: w, server: try await Server(port, try Site(Self.site)), key: key)
    }

    @Test func offersAfterLogin() async throws {
        let p = try await page(18801); defer { p.window.close() }
        let site = "127.0.0.1:18801"
        // Yanlış şifre: form geri gelir, sorulmaz.
        try await p.open("/yanlis.html")
        try await p.type("ayse@a.com", "u"); try await p.type("hatali", "p")
        p.click(100, 175)
        try await Task.sleep(for: .seconds(2))
        #expect(p.tab.assist.offer == nil)

        try await p.open("/giris.html")
        try await p.type("ayse@a.com", "u"); try await p.type("dogru1", "p")
        p.click(100, 175)
        try await eventually("soruldu") { p.tab.assist.offer != nil }
        let offer = p.tab.assist.offer!
        #expect(offer.site == site && offer.user == "ayse@a.com" && offer.password == "dogru1" && !offer.isUpdate)
        p.tab.assist.save(offer, user: offer.user)
        #expect(p.store.items(for: site).count == 1 && p.key.asked == 0)

        // Aynı şifreyle yeniden giriş sormaz; değişen şifre güncellemeyi sorar.
        try await p.open("/giris.html")
        try await p.type("ayse@a.com", "u"); try await p.type("dogru1", "p")
        p.click(100, 175)
        try await Task.sleep(for: .seconds(2))
        #expect(p.tab.assist.offer == nil)
        try await p.open("/giris.html")
        try await p.type("ayse@a.com", "u"); try await p.type("yeni2", "p")
        p.click(100, 175)
        try await eventually("güncelleme soruldu") { p.tab.assist.offer?.isUpdate == true }
        p.tab.assist.never(p.tab.assist.offer!)
        #expect(p.store.never == [site] && p.tab.assist.offer == nil)
    }

    @Test func offersWithoutNavigationAndInSteps() async throws {
        let p = try await page(18802); defer { p.window.close() }
        try await p.open("/tek.html")
        try await p.type("ayse", "u"); try await p.type("tek1", "p")
        p.click(100, 175)
        try await eventually("sayfa yenilenmeden") { p.tab.assist.offer?.password == "tek1" }
        p.tab.assist.offer = nil

        try await p.open("/adim1.html")
        try await p.type("iki@adim.com", "u")
        p.click(100, 175)
        try await eventually("ikinci adım") { p.tab.webView?.url?.path() == "/adim2.html" && p.tab.webView?.isLoading == false }
        try await p.type("adim2", "p")
        p.click(100, 175)
        try await eventually("iki adım") { p.tab.assist.offer != nil }
        #expect(p.tab.assist.offer?.user == "iki@adim.com" && p.tab.assist.offer?.password == "adim2")
        p.tab.assist.offer = nil

        // Şifre değiştirme: tekrar edilen yeni şifre alınır.
        try await p.open("/kayit.html")
        try await p.type("a@a.com", "u"); try await p.type("eski", "e"); try await p.type("yepyeni", "p"); try await p.type("yepyeni", "t")
        p.click(100, 175)
        try await eventually("değişen şifre") { p.tab.assist.offer?.password == "yepyeni" }
    }

    @Test func neverAsksWhenItShouldNot() async throws {
        let p = try await page(18803); defer { p.window.close() }
        try await p.open("/kart.html")
        try await p.type("ayse", "u"); try await p.type("123", "p")
        p.click(100, 175)
        try await Task.sleep(for: .seconds(2))
        #expect(p.tab.assist.offer == nil)
        p.browser.settings.values.savesPasswords = false
        try await p.open("/giris.html")
        try await p.type("ayse", "u"); try await p.type("x", "p")
        p.click(100, 175)
        try await Task.sleep(for: .seconds(2))
        #expect(p.tab.assist.offer == nil)
        #expect(Browser(isTemporary: true, passwords: PasswordStore()).passwords == nil)
        // Sayfanın kendi kodu yardımcıyı göremez.
        #expect(try await p.js("return typeof woxPassword + typeof window.webkit?.messageHandlers?.woxPassword") as? String == "undefinedundefined")
    }

    @Test func fillsOnlyWhenChosen() async throws {
        let p = try await page(18804); defer { p.window.close() }
        let site = "127.0.0.1:18804"
        try p.store.set("s1", site: site, user: "ayse")
        try p.store.set("s2", site: site, user: "can")
        try p.store.set("başka", site: "127.0.0.1", user: "yabancı")
        try await p.open("/giris.html")
        _ = try await p.js("window.olay=0;document.getElementById('p').addEventListener('input',()=>window.olay++)")
        #expect(p.tab.assist.menu == nil)
        p.click(150, 115)
        try await eventually("liste açıldı") { p.tab.assist.menu != nil }
        let menu = p.tab.assist.menu!, content = p.window.contentView!, web = p.tab.webView!
        #expect(Set(menu.items.map(\.user)) == ["ayse", "can"] && p.key.asked == 0)
        let expected = content.convert(CGRect(x: 50, y: 100, width: 200, height: 30), from: web)
        #expect(abs(menu.field.minX - expected.minX) < 1 && abs(menu.field.minY - expected.minY) < 1 && menu.field.width > 199)
        #expect(try await p.value("p") == "")
        p.tab.assist.pick(menu.items.first { $0.user == "can" }!)
        try await eventually("doldu") { try await p.value("p") == "s2" }
        #expect(try await p.value("u") == "can" && p.tab.assist.menu == nil && p.key.asked == 1)
        #expect(try await p.js("return window.olay") as? Int == 1)
        // Doldurduğumuz şifre yeniden sorulmaz.
        p.click(100, 175)
        try await Task.sleep(for: .seconds(2))
        #expect(p.tab.assist.offer == nil && p.tab.webView?.title == "ev")

        // Bülten kutusunda ve kayıtsız sitede liste açılmaz.
        try await p.open("/bulten.html")
        p.click(150, 55)
        try await Task.sleep(for: .milliseconds(500))
        #expect(p.tab.assist.menu == nil)
    }

    @Test func refusesOtherSite() async throws {
        let key = MemoryKey(), p = try await page(18805, passwords: PasswordStore(lock: PasswordLock(key: key))); defer { p.window.close() }
        try p.store.set("s1", site: "127.0.0.1:18805", user: "ayse")
        try await p.open("/giris.html")
        p.click(150, 115)
        try await eventually("liste açıldı") { p.tab.assist.menu != nil }
        let menu = p.tab.assist.menu!
        // Onay beklenirken sayfa başka bir siteye geçti.
        let other = try await Server(18806, try Site(Self.site))
        p.tab.load(other["/giris.html"])
        try await eventually("öbür site") { p.tab.webView?.isLoading == false && p.tab.webView?.url?.port == 18806 }
        p.click(150, 115)
        try await Task.sleep(for: .milliseconds(300))
        let done = try? await p.tab.webView!.callAsyncJavaScript(PasswordForms.fill, arguments: ["scheme": "http", "host": "127.0.0.1", "port": 18805, "user": "ayse", "password": "s1"],
                                                                  contentWorld: PageWatch.world) as? Bool
        #expect(done == false && menu.items.count == 1)
        #expect(try await p.value("p") == "" && p.tab.assist.menu == nil)
    }

    @Test func keyboardChooses() async throws {
        let p = try await page(18807); defer { p.window.close() }
        for user in ["bir", "iki", "uc"] { try p.store.set("s-\(user)", site: "127.0.0.1:18807", user: user) }
        try await p.open("/giris.html")
        p.click(150, 115)
        try await eventually("liste açıldı") { p.tab.assist.menu != nil }
        let users = p.tab.assist.menu!.items.map(\.user)
        p.press(125); p.press(125)
        try await eventually("ikinci satır") { p.tab.assist.menu?.index == 1 }
        p.press(36, "\r")
        try await eventually("doldu") { try await p.value("u") == users[1] }
        #expect(try await p.value("p") == "s-\(users[1])" && p.tab.webView?.title == "giris")
        // Esc kapatır.
        p.click(150, 115)
        try await eventually("yeniden açıldı") { p.tab.assist.menu != nil }
        p.press(53, "\u{1B}")
        try await eventually("kapandı") { p.tab.assist.menu == nil }
    }

    /// Giriş formu başka sitenin çerçevesindeyse şifre o siteye aittir; form kalkınca sorulur.
    @Test func loginInsideFrame() async throws {
        let p = try await page(18808); defer { p.window.close() }
        try await p.open("/cerceve.html")
        try await eventually("çerçeve") { try await p.js("return window.hazir === true") as? Bool == true }
        p.click(150, 115)
        try await Task.sleep(for: .milliseconds(200))
        #expect(p.tab.assist.menu == nil)
        for (code, text) in [(0, "a"), (11, "b")] as [(UInt16, String)] { p.press(code, text) }
        try await Task.sleep(for: .milliseconds(200))
        p.press(36, "\r")
        try await eventually("soruldu") { p.tab.assist.offer != nil }
        #expect(p.tab.assist.offer?.site == "localhost:18808" && p.tab.assist.offer?.password == "ab")
    }
}
