import AppKit
import SwiftUI
import Testing
@testable import WoxBrowser

/// Terminal ekranı: gelen diziler, boyut, seçim, tuşlar ve gerçek tam ekran programlar.
@Suite(.timeLimit(.minutes(1))) struct TerminalTests {
    private func screen(_ text: String, _ c: Int = 10, _ r: Int = 4) -> TerminalScreen {
        let s = TerminalScreen(columns: c, rows: r)
        s.feed(text)
        return s
    }
    private func rows(_ s: TerminalScreen) -> [String] {
        s.screen.map { l in
            var t = String(l.cells.filter { $0.width > 0 }.map(\.text))
            while t.last == " " { t.removeLast() }
            return t
        }
    }

    @Test func writingAndMoving() {
        #expect(rows(screen("ab\r\ncd\rX\u{1B}[1;5HZ")) == ["ab  Z", "Xd", "", ""])
        // Sığmayan satır alta geçer; tam dolunca hemen geçmez.
        let s = screen("0123456789")
        #expect(s.cursor == .init(line: 0, column: 9))
        s.feed("ab")
        #expect(rows(s) == ["0123456789", "ab", "", ""] && s.screen[0].wraps)
        #expect(rows(screen("abcdef\u{1B}[3D\u{1B}[P\u{1B}[@+")) == ["abc+ef", "", "", ""])
        #expect(rows(screen("abcdef\u{1B}[3G\u{1B}[K")) == ["ab", "", "", ""])
        #expect(rows(screen("a\tb")) == ["a       b", "", "", ""])
    }

    @Test func scrollingKeepsHistory() {
        let s = screen("1\r\n2\r\n3\r\n4\r\n5\r\n6")
        #expect(rows(s) == ["3", "4", "5", "6"] && s.history.count == 2)
        #expect(s.text(from: .init(line: 0, column: 0), to: .init(line: 5, column: 10)) == "1\n2\n3\n4\n5\n6")
        // Kaydırma bölgesi geçmişe yazmaz.
        s.feed("\u{1B}[2;3r\u{1B}[3;1H\nX")
        #expect(rows(s) == ["3", "5", "X", "6"] && s.history.count == 2)
        s.feed("\u{1B}[2;1H\u{1B}M\u{1B}[r\u{1B}[1;1H\u{1B}[2M")
        #expect(rows(s) == ["5", "6", "", ""])
        for _ in 0..<(TerminalScreen.limit + 2000) { s.feed("x\r\n") }
        #expect(s.history.count <= TerminalScreen.limit + 1000 && s.dropped > 0)
    }

    @Test func colorsAndModes() {
        let s = screen("\u{1B}[1;31mA\u{1B}[38;5;200mB\u{1B}[38:2::1:2:3mC\u{1B}[48;2;9;8;7mD\u{1B}[0mE", 20)
        let c = s.screen[0].cells
        #expect(c[0].style.bold && c[0].style.ink == .palette(1) && c[1].style.ink == .palette(200) && c[2].style.ink == .rgb(1, 2, 3))
        #expect(c[3].style.paper == .rgb(9, 8, 7) && c[4].style == .init())
        s.feed("\u{1B}[?1049h\u{1B}[HTAM EKRAN\u{1B}[?1;2004;1006;1000h")
        #expect(rows(s)[0] == "TAM EKRAN" && s.isAlternate && s.arrowsAreApplication && s.bracketsPaste && s.mouse == .click && s.mouseIsSGR)
        s.feed("\u{1B}[?1049l\u{1B}[?1;2004;1000l")
        #expect(rows(s)[0] == "ABCDE" && !s.isAlternate && s.mouse == .off && s.cursor.column == 5)
        var replies = ""
        s.reply = { replies += $0 }
        s.feed("\u{1B}[6n\u{1B}[c\u{1B}]0;baş lık\u{07}\u{1B}]2;son\u{1B}\\")
        #expect(replies == "\u{1B}[1;6R\u{1B}[?62;22c" && s.title == "son")
    }

    @Test func lettersOfAllWidths() {
        // Parça parça gelen UTF-8, geniş harfler, birleşen işaret, çizgi harfleri, bozuk bayt.
        let s = TerminalScreen(columns: 12, rows: 3)
        for b in "ğü日e\u{301}🙂".utf8 { s.feed([b]) }
        #expect(rows(s)[0] == "ğü日é🙂" && s.cursor.column == 7 && s.screen[0].cells[2].width == 2)
        s.feed("\u{1B}[1;4HX")
        #expect(rows(s)[0] == "ğü Xé🙂")
        s.feed("\r\n\u{1B}(0lqk\u{1B}(B|")
        #expect(rows(s)[1] == "┌─┐|")
        s.feed([0x0D, 0x0A, 0xFF, 0x41, 0xC3, 0x42])
        #expect(rows(s)[2] == "\u{FFFD}A\u{FFFD}B")
    }

    @Test func resizing() {
        let s = screen("1\r\n2\r\n3\r\n4")
        s.resize(columns: 6, rows: 2)
        #expect(rows(s) == ["3", "4"] && s.history.count == 2 && s.cursor.line == 1)
        s.resize(columns: 12, rows: 5)
        #expect(rows(s) == ["1", "2", "3", "4", ""] && s.history.isEmpty && s.cursor.line == 3)
        s.feed("\u{1B}[99;99H*")
        #expect(rows(s)[4] == String(repeating: " ", count: 11) + "*")
    }

    /// Rastgele diziler çökertmez.
    @Test func survivesGarbage() {
        var g = SystemRandomNumberGenerator()
        let s = TerminalScreen(columns: 20, rows: 6), finals = Array("@ABCDEFGHIJKLMPSTXZ`abcdefghlmnrsu".utf8)
        for i in 0..<30_000 {
            switch Int.random(in: 0..<6, using: &g) {
            case 0: s.feed([0x1B, 0x5B] + Array("\(Int.random(in: 0..<40, using: &g));\(Int.random(in: 0..<40, using: &g))".utf8) + [finals.randomElement(using: &g)!])
            case 1: s.feed([0x1B, UInt8.random(in: 0x20...0x7E, using: &g)])
            case 2: s.feed("日🙂a\u{301}")
            case 3: s.feed("\u{1B}[?\([1, 6, 7, 47, 1047, 1048, 1049].randomElement(using: &g)!)\(Bool.random(using: &g) ? "h" : "l")")
            case 4: s.feed((0..<5).map { _ in UInt8.random(in: 0...255, using: &g) })
            default: if i % 50 == 0 { s.resize(columns: .random(in: 2...40, using: &g), rows: .random(in: 1...12, using: &g)) } else { s.feed("\r\n") }
            }
        }
        #expect(s.screen.count == s.rows && s.screen.allSatisfy { $0.cells.count == s.columns } && s.cursor.line < s.rows && s.cursor.column < s.columns)
    }

    @Test func keysAndPaste() {
        #expect(TerminalView.sequence(NSUpArrowFunctionKey, [], application: false) == "\u{1B}[A")
        #expect(TerminalView.sequence(NSUpArrowFunctionKey, [], application: true) == "\u{1B}OA")
        #expect(TerminalView.sequence(NSLeftArrowFunctionKey, .control, application: true) == "\u{1B}[1;5D")
        #expect(TerminalView.sequence(NSF5FunctionKey, [], application: false) == "\u{1B}[15~" && TerminalView.sequence(97, [], application: false) == nil)
        let v = TerminalView(screen: TerminalScreen())
        var sent: [UInt8] = []
        v.onInput = { sent += $0 }
        v.paste(text: "a\nb")
        #expect(String(decoding: sent, as: UTF8.self) == "a\rb")
        sent = []
        v.screen.feed("\u{1B}[?2004h")
        v.paste(text: "a\u{1B}[201~rm\n")      // yapıştırmayı erken bitirip komut çalıştıramaz
        #expect(String(decoding: sent, as: UTF8.self) == "\u{1B}[200~a[201~rm\r\u{1B}[201~")
        sent = []
        func key(_ s: String, _ code: UInt16, _ f: NSEvent.ModifierFlags = []) {
            v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!)
        }
        key("\u{03}", 8, .control); key("\r", 36); key("\u{7F}", 51)
        v.insertText("ş", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(sent == [3, 13, 127] + Array("ş".utf8))
    }

    /// Program terminalin sahibi olmalı: boyut değişimini öğrenir, uygulama ölürse o da kapanır.
    @Test func ownsItsTerminal() async throws {
        let t = try PseudoTerminal("/usr/bin/perl", ["-e", "$|=1; $SIG{WINCH}=sub{print \"boyut\\n\"}; open(T,'/dev/tty') and print \"sahip @ARGV\\n\"; sleep 1 while 1", "a b", "$x"], environment: [:], columns: 80, rows: 24)
        var out = "", code: Int32?
        t.onOutput = { out += String(decoding: $0, as: UTF8.self) }
        t.onExit = { code = $0 }
        t.start()
        try await eventually("sahip") { out.contains("sahip a b $x") }
        t.resize(columns: 90, rows: 30)
        try await eventually("boyut") { out.contains("boyut") }
        t.hangUp()
        try await eventually("kapandı") { code == 129 }
    }

    /// Gerçek programlar: ekranı doğru kurup çıkınca eskisine dönüyor mu?
    @Test func fullScreenPrograms() async throws {
        let site = try Site([:]), file = site["yazi.txt"]
        try Data((1...200).map { "satır \($0) ğüşıöç" }.joined(separator: "\n").utf8).write(to: file)
        let s = TerminalScreen(columns: 80, rows: 24)
        s.feed("önceki")
        func run(_ program: String, _ args: [String]) throws -> (PseudoTerminal, () -> Int32?) {
            let t = try PseudoTerminal(program, args, environment: ["TERM": "xterm-256color", "LANG": "en_US.UTF-8", "HOME": site.root.path], columns: 80, rows: 24)
            var code: Int32?
            t.onOutput = { s.feed($0) }
            t.onExit = { code = $0 }
            s.reply = { [weak t] in t?.write(Array($0.utf8)) }
            t.start()
            return (t, { code })
        }
        let (vim, vimCode) = try run("/usr/bin/vim", ["-u", "NONE", "-N", file.path])
        try await eventually("vim") { rows(s)[0] == "satır 1 ğüşıöç" && rows(s)[22] == "satır 23 ğüşıöç" }
        #expect(s.isAlternate)
        vim.write(Array("GoYeni satır çığ\u{1B}:wq\r".utf8))
        try await eventually("vim kapandı") { vimCode() != nil }
        #expect(vimCode() == 0 && !s.isAlternate && s.visibleText.contains("önceki"))
        #expect(try String(contentsOf: file, encoding: .utf8).hasSuffix("satır 200 ğüşıöç\nYeni satır çığ\n"))

        let (less, lessCode) = try run("/usr/bin/less", [file.path])
        try await eventually("less") { rows(s)[0] == "satır 1 ğüşıöç" }
        less.write([0x20])
        try await eventually("sonraki sayfa") { rows(s)[0] == "satır 24 ğüşıöç" }
        s.resize(columns: 60, rows: 10); less.resize(columns: 60, rows: 10)
        try await eventually("küçüldü") { rows(s)[8].hasPrefix("satır") && rows(s)[9].hasPrefix(":") }
        less.write(Array("q".utf8))
        try await eventually("less kapandı") { lessCode() == 0 }

        s.resize(columns: 80, rows: 24)
        let (top, topCode) = try run("/usr/bin/top", ["-n", "5"])
        try await eventually("top") { s.visibleText.contains("Processes:") && s.visibleText.contains("PID") }
        top.hangUp()
        try await eventually("top kapandı") { topCode() != nil }
    }
}

/// Sunucu kayıtları.
@Suite(.timeLimit(.minutes(1))) struct SSHStoreTests {
    private func server(_ host: String = "203.0.113.10") -> SSHServer {
        var s = SSHServer(); s.name = "Canlı"; s.host = host; s.user = "root"
        return s
    }

    @Test func savingAndMoving() async throws {
        let file = try Site([:])["ssh.json"], key = MemoryKey(), lock = PasswordLock(key: key), store = SSHStore(file: file, lock: lock)
        var s = server()
        try await store.save(s, secret: .set("CokGizli42"))
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(key.asked == 0 && !text.contains("CokGizli42"))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        s = try #require(SSHStore(file: file, lock: lock).items.first)
        #expect(try await store.secret(of: s) == "CokGizli42")
        // Adı değişince şifre olduğu gibi kalır; adresi değişince kilit açılıp yeniden mühürlenir.
        lock.close()
        s.name = "Yeni"
        try await store.save(s, secret: .keep)
        #expect(key.asked == 1)
        s.port = 2222
        try await store.save(s, secret: .keep)
        #expect(key.asked == 2)
        #expect(try await store.secret(of: store.items[0]) == "CokGizli42")
        #expect(store.items.count == 1)
        // Dosyada adresi değiştirilen kaydın şifresi açılmaz.
        var forged = store.items[0]; forged.host = "sahte.com"
        await #expect(throws: PasswordProblem.self) { try await store.secret(of: forged) }
        s.method = .key; s.keyPath = file.path
        try await store.save(s, secret: .keep)
        #expect(store.items[0].secret == nil)
        try store.delete(s.id)
        #expect(SSHStore(file: file, lock: lock).items.isEmpty)
    }

    @Test func validation() throws {
        #expect(server().problem == nil && server("::1").problem == nil)
        for bad in ["", "-oProxyCommand=x", "a b", "root@a.com", "a;b", "$(x)"] { #expect(server(bad).problem != nil, "\(bad)") }
        var s = server(); s.user = "-x"; #expect(s.problem != nil)
        s = server(); s.port = 0; #expect(s.problem != nil)
        s = server(); s.method = .key; s.keyPath = "/yok/anahtar"; #expect(s.problem != nil)
        let file = try Site([:])["id_a.pub"]
        try Data("x".utf8).write(to: file)
        s.keyPath = file.path; #expect(s.problem?.contains(".pub") == true)
        s = server(); s.port = 2200
        let a = SSHSession.arguments(for: s, ready: "true")
        #expect(Array(a.suffix(2)) == ["--", "203.0.113.10"] && a.contains("2200") && !a.contains("-i"))
    }

    @Test func eachProfileHasItsOwn() async throws {
        let m = ProfileManager(root: try Site([:]).root, passwordKey: MemoryKey())
        let work = m.add(name: "İş"), a = m.browser(for: Profile.firstID), b = m.browser(for: work.id), t = m.browser(for: m.addTemporary().id)
        try await a.ssh.save(server(), secret: .remove)
        #expect(a.ssh.items.count == 1 && b.ssh.items.isEmpty && t.ssh.items.isEmpty)
        #expect(a.sibling(sessionFile: nil).ssh === a.ssh)
    }

    @Test func tabsAndPages() async throws {
        let store = SSHStore(), s = server("127.0.0.1")
        try await store.save(s, secret: .remove)
        let b = Browser(ssh: store)
        b.show(.ssh)
        #expect(b.tabs.count == 1 && b.active.internalPage == .ssh && b.active.terminal == nil)
        // Eski oturumdan gelen sekme kendiliğinden bağlanmaz.
        b.newTab(url: InternalPage.sshURL(s.id))
        #expect(b.active.openTerminal()?.state == .idle && b.active.displayTitle == "Canlı")
        b.show(.ssh)
        #expect(b.tabs.count == 2 && InternalPage.sshID(b.active.url) == nil)
        b.newTab(url: InternalPage.sshURL(UUID()))
        #expect(b.active.openTerminal() == nil)
    }

    @Test func opensBesideThePage() async throws {
        let store = SSHStore()
        var one = server("127.0.0.1"), two = server("127.0.0.1")
        one.port = 1; two.port = 1; one.method = .password; two.method = .password
        try await store.save(one, secret: .remove); try await store.save(two, secret: .remove)
        let b = Browser(ssh: store)
        #expect(b.settings.values.sshPlace == .tab)
        b.settings.values.sshPlace = .panel
        b.connect(to: one)
        let first = try #require(b.sideTerminal)
        #expect(b.panel == .terminal && b.tabs.count == 1 && first.terminal?.server.id == one.id)
        // Başka panel açılınca bağlantı kesilmez; sunucuya yeniden tıklayınca geri gelir.
        b.showsChat = true
        #expect(b.sideTerminal === first && first.terminal?.isLive == true)
        b.connect(to: one)
        #expect(b.panel == .terminal && b.sideTerminal === first)
        // İkinci sunucu paneli alır, ilki sekmeye geçer.
        b.connect(to: two)
        #expect(b.sideTerminal !== first && b.tabs.contains { $0 === first } && first.terminal?.isLive == true)
        // Sekmedeki bağlantı istenince yanda açılır, paneldeki sekmeye.
        b.connect(to: one, in: .panel)
        #expect(b.sideTerminal === first && !b.tabs.contains { $0 === first } && b.tabs.contains { $0.terminal?.server.id == two.id })
        b.moveSideTerminalToTab()
        #expect(b.sideTerminal == nil && b.panel == nil && b.active === first)
        b.connect(to: one, in: .panel)
        b.closeSideTerminal()
        #expect(b.sideTerminal == nil && b.panel == nil && first.terminal?.isLive == false)
        b.shutDown(saving: false)
    }
}

/// Bu Mac'te, yalnızca kendisine açık geçici bir sshd ile gerçek bağlantı.
@Suite(.serialized, .timeLimit(.minutes(2)), .enabled(if: ProcessInfo.processInfo.environment["CI"] == nil)) struct SSHConnectionTests {
    final class Daemon {
        let folder: URL, port: Int
        private let process = Process()
        var key: String { folder.appending(path: "anahtar").path }

        init(_ port: Int, passphrase: String = "") async throws {
            self.port = port
            folder = try Site([:]).root
            func keygen(_ name: String, _ pass: String) async throws {
                // Process, bağımsız değişkendeki "ğ"yi iki parçaya ayırıyor; parola başka olurdu.
                let t = try PseudoTerminal("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", pass, "-f", folder.appending(path: name).path], environment: [:], columns: 80, rows: 24)
                var code: Int32?
                t.onExit = { code = $0 }
                t.start()
                try await eventually("anahtar") { code == 0 }
            }
            try await keygen("sunucu", ""); try await keygen("anahtar", passphrase)
            try FileManager.default.copyItem(at: folder.appending(path: "anahtar.pub"), to: folder.appending(path: "izinli"))
            try Data("""
                ListenAddress 127.0.0.1
                Port \(port)
                HostKey \(folder.path)/sunucu
                AuthorizedKeysFile \(folder.path)/izinli
                PidFile none
                StrictModes no
                UsePAM no
                PasswordAuthentication yes
                KbdInteractiveAuthentication no
                """.utf8).write(to: folder.appending(path: "ayar"))
            process.executableURL = URL(filePath: "/usr/sbin/sshd")
            process.arguments = ["-D", "-e", "-f", folder.appending(path: "ayar").path]
            process.standardError = FileHandle(forWritingAtPath: { FileManager.default.createFile(atPath: $0, contents: nil); return $0 }(folder.appending(path: "gunluk").path))
            try process.run()
            try await Task.sleep(for: .milliseconds(400))
        }

        func server(user: String = NSUserName()) -> SSHServer {
            var s = SSHServer(); s.name = "Deneme"; s.host = "127.0.0.1"; s.port = port; s.user = user; s.method = .key; s.keyPath = key
            return s
        }
        var options: [String] { ["-F", "/dev/null", "-o", "UserKnownHostsFile=\(folder.path)/bilinen", "-o", "GlobalKnownHostsFile=/dev/null"] }
        deinit { process.terminate() }
    }

    private func session(_ d: Daemon, _ s: SSHServer, _ store: SSHStore) -> SSHSession {
        let x = SSHSession(server: s, store: store)
        x.extraOptions = d.options
        return x
    }

    @Test func connectsRunsAndCloses() async throws {
        let d = try await Daemon(18821), store = SSHStore()
        var s = d.server(); s.startup = "cd /usr/bin; echo \"yer:$PWD\""
        try await store.save(s, secret: .remove)
        let x = session(d, s, store)
        x.start()
        // İlk bağlantıda sunucunun kimliği sorulur.
        try await eventually("kimlik soruldu") { x.question != nil }
        guard case .newHost(let print) = x.question!.kind else { Issue.record("\(x.question!)"); return }
        #expect(print.hasPrefix("SHA256:") && x.state == .connecting)
        x.answer("yes")
        try await eventually("bağlandı") { x.state == .connected }
        try await eventually("başlangıç komutu") { x.screen.visibleText.contains("yer:/usr/bin") }
        x.view.onInput(Array("stty size; echo son:$((40+2))\r".utf8))
        try await eventually("komut çalıştı") { x.screen.visibleText.contains("son:42") && x.screen.visibleText.contains("\(x.screen.rows) \(x.screen.columns)") }
        // Boyut değişince sunucu da öğrenir.
        x.view.setFrameSize(NSSize(width: 500, height: 300))
        x.view.onInput(Array("clear; stty size\r".utf8))
        try await eventually("yeni boyut") { x.screen.visibleText.contains("\(x.screen.rows) \(x.screen.columns)") }
        x.view.onInput(Array("exit\r".utf8))
        try await eventually("kapandı") { x.state == .ended(nil) }
        // Kimlik bir kez onaylanır.
        x.restart()
        try await eventually("yeniden bağlandı") { x.state == .connected }
        #expect(x.question == nil)
        x.end()
        #expect(x.state == .ended(nil))
    }

    @Test func passphraseComesFromTheVault() async throws {
        let d = try await Daemon(18822, passphrase: "parola ğ'\"$1"), key = MemoryKey(), store = SSHStore(lock: PasswordLock(key: key)), s = d.server()
        try await store.save(s, secret: .set("parola ğ'\"$1"))
        func folders() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("wox-ssh-") }.sorted() }
        let x = session(d, s, store), before = try folders()
        x.start()
        try await eventually("kimlik soruldu") { x.question != nil }
        x.answer("yes")
        try await eventually("kayıtlı parolayla bağlandı") { x.state == .connected }
        #expect(key.asked == 1)
        x.end()
        // Kayıtlı parola yanlışsa kullanıcıya sorulur, doğrusu yazılınca bağlanır.
        try await store.save(s, secret: .set("yanlış"))
        x.restart()
        try await eventually("yeniden soruldu") { x.question?.kind == .secret }
        #expect(x.question?.isRetry == true)
        x.answer("parola ğ'\"$1")
        try await eventually("bağlandı") { x.state == .connected }
        x.end()
        // Boruların klasörü geride kalmaz.
        try await Task.sleep(for: .milliseconds(200))
        #expect(try folders() == before)
    }

    /// Var olmayan bir kullanıcıyla: gerçek hesaba yanlış şifre denenmez.
    @Test func passwordPrompts() async throws {
        let d = try await Daemon(18823), store = SSHStore()
        var s = d.server(user: "wox-olmayan"); s.method = .password; s.keyPath = ""
        try await store.save(s, secret: .set("bir"))
        let x = session(d, store.items[0], store)
        x.start()
        try await eventually("kimlik soruldu") { x.question != nil }
        x.answer("yes")
        try await eventually("ikinci kez soruldu") { x.question?.kind == .secret }
        #expect(x.question?.isRetry == true && x.question?.text.contains("password") == true)
        x.answer("iki")
        try await eventually("üçüncü") { x.question != nil }
        x.answer("üç")
        try await eventually("reddedildi") { if case .ended(let m) = x.state { return m?.contains("kabul etmedi") == true }; return false }
        x.restart()
        try await eventually("yine sordu") { x.question != nil }
        x.answer(nil)
        #expect(x.state == .ended(nil))
    }

    @Test func explainsFailures() async throws {
        let store = SSHStore()
        var s = SSHServer(); s.host = "127.0.0.1"; s.port = 1; s.user = "x"
        try await store.save(s, secret: .remove)
        let x = SSHSession(server: s, store: store)
        x.extraOptions = ["-F", "/dev/null"]
        x.start()
        try await eventually("reddedildi") { x.state == .ended("Sunucu bu portta bağlantı kabul etmiyor. Portu denetle.") }
    }
}
