import AppKit
import Observation

/// Bir sekmedeki SSH bağlantısı. Bağlantıyı Mac'in kendi `ssh` programı kurar; `~/.ssh` ayarları geçerlidir.
@Observable
final class SSHSession {
    enum State: Equatable { case idle, connecting, connected, ended(String?) }

    /// ssh'ın kullanıcıya sorduğu şey.
    struct Question: Identifiable, Equatable {
        enum Kind: Equatable { case newHost(fingerprint: String), secret, visible }
        let id = UUID()
        let kind: Kind
        let text: String
        /// Önceki yanıt kabul edilmedi.
        var isRetry = false
    }

    private(set) var server: SSHServer
    private(set) var state = State.idle
    private(set) var question: Question?
    @ObservationIgnored let screen = TerminalScreen()
    @ObservationIgnored private(set) lazy var view = makeView()

    @ObservationIgnored private let store: SSHStore
    @ObservationIgnored private var terminal: PseudoTerminal?
    @ObservationIgnored private var channel: AskChannel?
    @ObservationIgnored private var saved: String?
    @ObservationIgnored private var asked = 0
    /// Bu denemede ssh'ın yazdıkları; hatanın nedenini bulmak için.
    @ObservationIgnored private var early: [UInt8] = []
    @ObservationIgnored private var startupTimer: Task<Void, Never>?
    @ObservationIgnored private var startupLimit: ContinuousClock.Instant?
    /// Her bağlanma denemesi; eskisinden kalan olaylar yok sayılır.
    @ObservationIgnored private var round = 0
    @ObservationIgnored var onOpen: (URL) -> Void = { _ in }
    /// Testler kendi ayar ve bilinen sunucu dosyalarını verir.
    @ObservationIgnored var extraOptions: [String] = []

    init(server: SSHServer, store: SSHStore) {
        self.server = server
        self.store = store
    }

    private func makeView() -> TerminalView {
        let v = TerminalView(screen: screen)
        v.onInput = { [weak self] in self?.terminal?.write($0) }
        v.onResize = { [weak self] in self?.terminal?.resize(columns: $0, rows: $1) }
        v.onOpen = { [weak self] in self?.onOpen($0) }
        screen.reply = { [weak self] in self?.terminal?.write(Array($0.utf8)) }
        return v
    }

    var isLive: Bool { state == .connecting || state == .connected }

    // MARK: Bağlanma

    func start() {
        guard !isLive else { return }
        server = store.item(server.id) ?? server
        state = .connecting
        round += 1
        asked = 0
        early = []
        let mine = round
        _ = view
        Task {
            do {
                let secret = try await store.secret(of: server)
                guard mine == round, state == .connecting else { return }
                saved = secret
                try launch()
            } catch {
                guard mine == round else { return }
                finish(error.localizedDescription)
            }
        }
    }

    static func arguments(for s: SSHServer, ready: String, extra: [String] = []) -> [String] {
        var a = ["-tt", "-p", "\(s.port)", "-l", s.user,
                 "-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=3", "-o", "ControlPath=none",
                 // Giriş başarılı olunca bu Mac'te çalışır; bağlandığımızı buradan anlarız.
                 "-o", "PermitLocalCommand=yes", "-o", "LocalCommand=\(ready)"]
        if s.method == .key {
            a += ["-i", SSHServer.expand(s.keyPath).replacing("%", with: "%%"), "-o", "IdentitiesOnly=yes", "-o", "PreferredAuthentications=publickey,keyboard-interactive"]
        } else {
            a += ["-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=password,keyboard-interactive"]
        }
        return a + extra + ["--", s.host]
    }

    private func launch() throws {
        if let problem = server.problem { throw PasswordProblem.failed(problem) }
        let channel = try AskChannel()
        channel.onAsk = { [weak self, weak channel] text in if let self, self.channel === channel { ask(text) } }
        channel.onReady = { [weak self, weak channel] in if let self, self.channel === channel { connected() } }
        self.channel = channel

        var environment = ProcessInfo.processInfo.environment.filter { ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "SSH_AUTH_SOCK"].contains($0.key) }
        environment.merge(["TERM": "xterm-256color", "COLORTERM": "truecolor", "LANG": "C.UTF-8", "SHELL": "/bin/sh",
                           "SSH_ASKPASS": channel.script, "SSH_ASKPASS_REQUIRE": "force"]) { $1 }
        let t = try PseudoTerminal("/usr/bin/ssh", Self.arguments(for: server, ready: channel.readyCommand, extra: extraOptions),
                                   environment: environment, columns: screen.columns, rows: screen.rows)
        t.onOutput = { [weak self] in self?.received($0) }
        t.onExit = { [weak self, weak t] code in if let self, terminal === t { exited(code) } }
        terminal = t
        t.start()
    }

    private func received(_ bytes: [UInt8]) {
        let before = screen.history.count + screen.dropped
        if state == .connecting, early.count < 16384 { early += bytes }
        screen.feed(bytes)
        view.changed(added: screen.history.count + screen.dropped - before)
        if startupLimit != nil { scheduleStartup() }
    }

    private func connected() {
        guard state == .connecting else { return }
        state = .connected
        saved = nil
        question = nil
        if !server.startup.isEmpty {
            startupLimit = .now + .seconds(4)
            scheduleStartup()
        }
    }

    /// Karşılama yazısı ve kabuk hazır olsun diye çıktı durulunca yazılır.
    private func scheduleStartup() {
        guard let limit = startupLimit else { return }
        startupTimer?.cancel()
        startupTimer = Task { [weak self] in
            guard (try? await Task.sleep(for: min(.milliseconds(500), max(.zero, limit - .now)))) != nil, let self, startupLimit != nil else { return }
            startupLimit = nil
            let lines = server.startup.split(whereSeparator: \.isNewline).joined(separator: "\r")
            terminal?.write(Array("\(lines)\r".utf8))
        }
    }

    // MARK: Sorular

    private func ask(_ text: String) {
        let low = text.lowercased()
        if low.contains("yes/no") {
            let print = text.firstMatch(of: /SHA256:[A-Za-z0-9+\/=]+/).map { String($0.output) } ?? ""
            question = Question(kind: .newHost(fingerprint: print), text: text)
            return
        }
        let isSecret = server.method == .password ? low.contains("password") || low.contains("parola") || low.contains("şifre") : low.contains("passphrase")
        if isSecret, let s = saved {
            saved = nil
            asked += 1
            channel?.answer(s)
            return
        }
        question = Question(kind: low.contains("code") || low.contains("otp") ? .visible : .secret,
                            text: text.trimmingCharacters(in: .whitespacesAndNewlines), isRetry: isSecret && asked > 0)
        if isSecret { asked += 1 }
    }

    /// `nil`: vazgeç.
    func answer(_ text: String?) {
        guard question != nil else { return }
        question = nil
        channel?.answer(text)
        if text == nil { end() }
        view.window?.makeFirstResponder(view)
    }

    // MARK: Bitiş

    private func exited(_ code: Int32) {
        let wasConnected = state == .connected
        if !wasConnected { finish(Self.explain(String(decoding: early, as: UTF8.self))) }
        else { finish(code == 255 ? "Bağlantı koptu." : nil) }
    }

    /// ssh'ın İngilizce hatasının kısa açıklaması; tam metin terminalde durur.
    static func explain(_ text: String) -> String {
        let known = [
            ("REMOTE HOST IDENTIFICATION HAS CHANGED", "Sunucunun kimliği değişmiş. Sunucu yeniden kurulduysa olağandır; değilse araya giren biri olabilir. Emin olmadan bağlanma."),
            ("UNPROTECTED PRIVATE KEY", "Anahtar dosyasını başkaları da okuyabiliyor, ssh bu yüzden kullanmadı. Sunucuyu düzenleyip izinlerini düzelt."),
            ("Permission denied", "Sunucu girişi kabul etmedi. Kullanıcı adını, şifreyi ya da anahtarı denetle."),
            ("Too many authentication failures", "Sunucu girişi kabul etmedi. Kullanıcı adını, şifreyi ya da anahtarı denetle."),
            ("Connection refused", "Sunucu bu portta bağlantı kabul etmiyor. Portu denetle."),
            ("Could not resolve hostname", "Sunucu adı bulunamadı."),
            ("Host key verification failed", "Sunucunun kimliği onaylanmadı."),
            ("timed out", "Sunucu yanıt vermedi. Adresi, portu ve güvenlik duvarını denetle."),
            ("No route to host", "Sunucuya ulaşılamıyor. Adresi ve ağ bağlantını denetle."),
        ]
        return known.first { text.contains($0.0) }?.1 ?? "Bağlanılamadı."
    }

    private func finish(_ message: String?) {
        round += 1
        state = .ended(message)
        question = nil
        saved = nil
        startupTimer?.cancel()
        startupLimit = nil
        channel?.close()
        channel = nil
        terminal = nil
        view.needsDisplay = true
    }

    /// Sekme kapanınca çağrılır.
    func end() {
        guard isLive else { return }
        terminal?.hangUp()
        // Programın kapandığını izleyen nesne, o bitene kadar yaşasın.
        if let t = terminal { t.onOutput = { _ in }; t.onExit = { _ in withExtendedLifetime(t) {} ; t.onExit = { _ in } } }
        finish(nil)
    }

    /// Yeniden bağlanırken önceki çıktı durur.
    func restart() {
        guard !isLive else { return }
        if screen.isAlternate { screen.feed("\u{1B}[?1049l") }
        screen.feed("\u{1B}[!p\u{1B}[?1000;1002;1003;1004;1006;2004l\u{1B}[0m\r\n")
        start()
    }
}

/// ssh şifreyi terminalden değil, verdiğimiz küçük betikten ister. Betik soruyu buraya iletir ve yanıtı bekler.
/// Şifre dosyaya, ortam değişkenine ya da komut satırına yazılmaz; yalnızca bu kullanıcının açabildiği bir borudan geçer.
final class AskChannel {
    var onAsk: (String) -> Void = { _ in }
    var onReady: () -> Void = {}

    let folder: URL
    var script: String { folder.appending(path: "sor").path }
    var readyCommand: String { "printf 'H\\0' > '\(folder.appending(path: "soru").path)'" }
    private var questions: Int32 = -1, answers: Int32 = -1
    private var source: DispatchSourceRead?
    private var buffer: [UInt8] = []

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wox-ssh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let text = """
            #!/bin/sh
            d='\(folder.path)'
            printf 'S%s\\0' "$1" > "$d/soru"
            IFS= read -r a < "$d/yanit" || exit 1
            case "$a" in 1*) printf '%s\\n' "${a#1}";; *) exit 1;; esac
            """
        try Data(text.utf8).write(to: URL(filePath: script))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script)
        func pipe(_ name: String) throws -> Int32 {
            let path = folder.appending(path: name).path
            guard mkfifo(path, 0o600) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            // İki yönlü açılınca karşı uç gelip gitse de boru kapanmaz.
            let fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            return fd
        }
        questions = try pipe("soru")
        answers = try pipe("yanit")
        let s = DispatchSource.makeReadSource(fileDescriptor: questions, queue: .main)
        s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.read() } }
        s.resume()
        source = s
    }

    private func read() {
        var part = [UInt8](repeating: 0, count: 4096)
        let n = Darwin.read(questions, &part, part.count)
        guard n > 0 else { return }
        buffer += part[..<n]
        while let end = buffer.firstIndex(of: 0) {
            let message = String(decoding: buffer[..<end], as: UTF8.self)
            buffer.removeSubrange(...end)
            if message == "H" { onReady() } else if message.hasPrefix("S") { onAsk(String(message.dropFirst())) }
        }
    }

    func answer(_ text: String?) {
        guard answers >= 0 else { return }
        let line = Array(((text.map { "1" + $0.filter { !$0.isNewline } } ?? "0") + "\n").utf8)
        _ = write(answers, line, line.count)
    }

    func close() {
        guard answers >= 0 else { return }
        let a = questions, b = answers
        source?.setCancelHandler { @Sendable in Darwin.close(a); Darwin.close(b) }
        source?.cancel()
        source = nil
        questions = -1; answers = -1
        try? FileManager.default.removeItem(at: folder)
    }
}
