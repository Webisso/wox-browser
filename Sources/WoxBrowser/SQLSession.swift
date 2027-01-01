import AppKit
import Observation

/// Kenar çubuğundaki bir tablo ya da görünüm.
struct SQLTable: Identifiable, Hashable {
    let name: String
    let isView: Bool
    var id: String { name }
}

/// Sunucudaki bir veritabanı; tabloları açılınca okunur.
@Observable
final class SQLDatabase: Identifiable {
    let name: String
    /// Henüz okunmadıysa nil.
    var tables: [SQLTable]?
    var isLoading = false
    var isExpanded = false
    var problem: String?
    /// Tablolarındaki sütun adları; sorgu düzenleyicisi tamamlamada önerir.
    var words: [String] = []
    var id: String { name }

    init(name: String) { self.name = name }

    static let system: Set<String> = ["information_schema", "performance_schema", "mysql", "sys"]
    var isSystem: Bool { Self.system.contains(name.lowercased()) }
}

/// Kayıtlı bir SSH sunucusu üzerinden bu Mac'te açılan port; veritabanı bağlantıları buradan geçer.
/// Bağlantıyı Mac'in kendi `ssh` programı kurar, sorularını terminal sekmesiyle aynı yoldan iletir.
@Observable
final class SSHTunnel {
    let server: SSHServer
    private(set) var question: SSHSession.Question?
    /// Tünel kurulduktan sonra kapanırsa çağrılır.
    @ObservationIgnored var onEnd: (String) -> Void = { _ in }
    /// Testler kendi ayar ve bilinen sunucu dosyalarını verir.
    @ObservationIgnored var extraOptions: [String] = []

    @ObservationIgnored private let store: SSHStore
    @ObservationIgnored private let host: String
    @ObservationIgnored private let port: Int
    @ObservationIgnored private var terminal: PseudoTerminal?
    @ObservationIgnored private var channel: AskChannel?
    @ObservationIgnored private var saved: String?
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var early: [UInt8] = []
    @ObservationIgnored private var waiting: CheckedContinuation<Int, Error>?
    @ObservationIgnored private var localPort = 0
    @ObservationIgnored private var isReady = false

    init(server: SSHServer, store: SSHStore, host: String, port: Int) {
        self.server = server
        self.store = store
        self.host = host
        self.port = port
    }

    /// Şu an boş olan bir port.
    static func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { Darwin.close(fd) }
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0 }
        }
        guard ok else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        return Int(UInt16(bigEndian: a.sin_port))
    }

    /// Tüneli açar; bu Mac'te dinlenen portu verir. Şifre ya da onay gerekirse `question` dolar.
    func open() async throws -> Int {
        if let problem = server.problem { throw SQLError.broken("SSH sunucusu: \(problem)") }
        saved = try await store.secret(of: server)
        localPort = try Self.freePort()
        let channel = try AskChannel()
        channel.onAsk = { [weak self, weak channel] text in if let self, self.channel === channel { ask(text) } }
        channel.onReady = { [weak self, weak channel] in if let self, self.channel === channel { ready() } }
        self.channel = channel
        var environment = ProcessInfo.processInfo.environment.filter { ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "SSH_AUTH_SOCK"].contains($0.key) }
        environment.merge(["LANG": "C.UTF-8", "SHELL": "/bin/sh", "SSH_ASKPASS": channel.script, "SSH_ASKPASS_REQUIRE": "force"]) { $1 }
        let target = host.contains(":") ? "[\(host)]" : host
        let forward = ["-N", "-L", "127.0.0.1:\(localPort):\(target):\(port)", "-o", "ExitOnForwardFailure=yes"]
        let t = try PseudoTerminal("/usr/bin/ssh", SSHSession.arguments(for: server, ready: channel.readyCommand, extra: extraOptions + forward),
                                   environment: environment, columns: 120, rows: 24)
        t.onOutput = { [weak self] in if let self, early.count < 16384 { early += $0 } }
        t.onExit = { [weak self, weak t] _ in if let self, terminal === t { exited() } }
        terminal = t
        t.start()
        return try await withCheckedThrowingContinuation { waiting = $0 }
    }

    private func ready() {
        guard !isReady else { return }
        isReady = true
        question = nil
        saved = nil
        waiting?.resume(returning: localPort)
        waiting = nil
    }

    private func ask(_ text: String) {
        let low = text.lowercased()
        if low.contains("yes/no") {
            let print = text.firstMatch(of: /SHA256:[A-Za-z0-9+\/=]+/).map { String($0.output) } ?? ""
            question = .init(kind: .newHost(fingerprint: print), text: text)
            return
        }
        let isSecret = server.method == .password ? low.contains("password") || low.contains("parola") || low.contains("şifre") : low.contains("passphrase")
        if isSecret, let s = saved {
            saved = nil
            asked += 1
            channel?.answer(s)
            return
        }
        question = .init(kind: low.contains("code") || low.contains("otp") ? .visible : .secret,
                         text: text.trimmingCharacters(in: .whitespacesAndNewlines), isRetry: isSecret && asked > 0)
        if isSecret { asked += 1 }
    }

    /// `nil`: vazgeç.
    func answer(_ text: String?) {
        guard question != nil else { return }
        question = nil
        channel?.answer(text)
        if text == nil { close() }
    }

    private func exited() {
        let wasReady = isReady, text = String(decoding: early, as: UTF8.self)
        tidy()
        if let w = waiting {
            waiting = nil
            w.resume(throwing: SQLError.broken("SSH tüneli açılamadı. " + (text.contains("forward") || text.contains("Address already in use") ? "Yerel port kullanılamadı; yeniden dene." : SSHSession.explain(text))))
        } else if wasReady { onEnd("SSH tüneli kapandı.") }
    }

    private func tidy() {
        isReady = false
        question = nil
        saved = nil
        channel?.close()
        channel = nil
        terminal = nil
    }

    func close() {
        guard let t = terminal else { return }
        t.hangUp()
        // Açılmayı bekleyen varsa program kapanınca haber alır.
        guard waiting == nil else { return }
        t.onOutput = { _ in }
        t.onExit = { _ in withExtendedLifetime(t) {}; t.onExit = { _ in } }
        tidy()
    }
}

/// Bir sekmedeki veritabanı bağlantısı: kenar çubuğundaki nesneler ve açık tablo/sorgu sekmeleri.
@Observable
final class SQLSession {
    enum State: Equatable { case idle, connecting(String), password(retry: Bool), connected, ended(String?) }

    private(set) var server: SQLServer
    private(set) var state = State.idle
    /// "MySQL 8.0.36" gibi.
    private(set) var product = ""
    private(set) var isSecure = false
    private(set) var databases: [SQLDatabase] = []
    private(set) var panes: [SQLPane] = []
    var selected: SQLPane.ID?
    /// Kenar çubuğundaki arama.
    var search = ""
    /// Süren dışa/içe aktarma.
    var job: SQLJob?
    /// Kısa süre gösterilen bilgi ya da hata.
    var notice: String?
    private(set) var tunnel: SSHTunnel?
    private(set) var isLoadingDatabases = false
    /// Sunucu ters bölüyü kaçış işareti sayıyor mu?
    private(set) var usesBackslash = true

    @ObservationIgnored let store: SQLStore
    @ObservationIgnored private let ssh: SSHStore
    @ObservationIgnored private var target: SQLTarget?
    @ObservationIgnored private var main: MySQLConnection?
    @ObservationIgnored private var side: MySQLConnection?
    @ObservationIgnored private var opening: Task<MySQLConnection, Error>?
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var queryCount = 0
    /// Testler kendi ssh ayarlarını verir.
    @ObservationIgnored var tunnelOptions: [String] = []
    /// Kaydedilmemiş ayarlarla sınama bağlantısı: kayıttaki sunucuya bakmaz, şifre saklamaz.
    @ObservationIgnored var isDraft = false

    init(server: SQLServer, store: SQLStore, ssh: SSHStore) {
        self.server = server
        self.store = store
        self.ssh = ssh
    }

    var isLive: Bool { if case .connecting = state { true } else { state == .connected } }
    var activePane: SQLPane? { panes.first { $0.id == selected } }
    /// Kapanınca kaybolacak bir şey var mı?
    var hasUnsaved: Bool { panes.contains(where: \.isDirty) }

    // MARK: Bağlanma

    /// `password`: kullanıcının o an yazdığı şifre. `remember`: bağlanınca kaydedilsin.
    func start(password typed: String? = nil, remember: Bool = false) {
        guard !isLive else { return }
        if !isDraft { server = store.item(server.id) ?? server }
        if let problem = server.problem { state = .ended(problem); return }
        round += 1
        let mine = round
        state = .connecting("\(server.displayName) sunucusuna bağlanılıyor…")
        Task {
            do {
                var password = typed ?? ""
                if typed == nil { password = try await store.secret(of: server) ?? "" }
                guard mine == round else { return }
                var t = SQLTarget(host: server.host, port: server.port, user: server.user, password: password, database: server.database, tls: server.tls, serverName: server.host)
                if let id = server.tunnel {
                    guard let hop = ssh.item(id) else { throw SQLError.broken("Bu bağlantının geçtiği SSH sunucusu silinmiş. Düzenleyip başka birini seç.") }
                    state = .connecting("\(hop.displayName) üzerinden SSH tüneli açılıyor…")
                    let tunnel = SSHTunnel(server: hop, store: ssh, host: server.host, port: server.port)
                    tunnel.extraOptions = tunnelOptions
                    watch(tunnel)
                    self.tunnel = tunnel
                    t.port = try await tunnel.open()
                    t.host = "127.0.0.1"
                    guard mine == round else { return tunnel.close() }
                    state = .connecting("\(server.displayName) sunucusuna bağlanılıyor…")
                }
                let c: MySQLConnection
                do { c = try await MySQLConnection.open(t) } catch var e as SQLError where server.tunnel != nil && e.code == 0 {
                    e.message += " SSH sunucusundan \(server.host):\(server.port) adresine ulaşılamıyor olabilir."
                    throw e
                }
                guard mine == round else { return await c.close() }
                main = c
                target = t
                product = c.greeting.product
                isSecure = c.isSecure
                usesBackslash = (try? await c.query("SELECT @@sql_mode").first?.first)?.contains("NO_BACKSLASH_ESCAPES") != true
                try await readDatabases()
                guard mine == round else { return }
                state = .connected
                if remember, !isDraft, let typed, !typed.isEmpty {
                    try? await store.save(server, secret: .set(typed))
                    server = store.item(server.id) ?? server
                }
                if let first = databases.first(where: { $0.name == server.database }) ?? (databases.filter { !$0.isSystem }.count == 1 ? databases.first { !$0.isSystem } : nil) { toggle(first) }
                for pane in panes { pane.reconnected() }
            } catch {
                guard mine == round else { return }
                tunnel?.close()
                tunnel = nil
                if let e = error as? SQLError, e.isDenied { state = .password(retry: typed != nil || server.secret != nil) }
                else if case PasswordProblem.cancelled = error { finish(nil) } else { finish(error.localizedDescription) }
            }
        }
    }

    /// Tünel kendiliğinden kapanırsa bağlantı da biter.
    private func watch(_ tunnel: SSHTunnel) {
        tunnel.onEnd = { [weak self, weak tunnel] in if let self, self.tunnel === tunnel { finish($0) } }
    }

    private func finish(_ message: String?) {
        round += 1
        state = .ended(message)
        let old = [main, side].compactMap(\.self)
        main = nil
        side = nil
        opening = nil
        target = nil
        tunnel?.close()
        tunnel = nil
        for pane in panes { pane.disconnected() }
        Task { for c in old { await c.close() } }
    }

    /// Sekme kapanınca ya da "Bağlantıyı Kes" ile çağrılır.
    func end() {
        guard state != .idle else { return }
        if case .ended = state { return }
        finish(nil)
    }

    func restart() {
        guard !isLive else { return }
        start()
    }

    // MARK: Sorgu çalıştırma

    /// Ana bağlantı; kopmuşsa yeniden kurar.
    private func connection() async throws -> MySQLConnection {
        if let main, await main.isAlive() { return main }
        guard let target, state == .connected else { throw SQLError.broken("Bağlantı kapalı.") }
        if let opening { return try await opening.value }
        let task = Task { try await MySQLConnection.open(target) }
        opening = task
        defer { opening = nil }
        do {
            let c = try await task.value
            main = c
            return c
        } catch {
            if state == .connected { finish("Bağlantı koptu: \(error.localizedDescription)") }
            throw error
        }
    }

    /// Ana bağlantıda çalıştırır; okuma sorguları içindir. Bağlantı yarıda koparsa bir kez yeniden dener.
    func run(_ sql: String, maxRows: Int = .max) async throws -> [SQLResult] {
        let c = try await connection()
        do { return try await c.query(sql, maxRows: maxRows) } catch let e as SQLError where e.isFatal {
            if main === c { main = nil }
            return try await connection().query(sql, maxRows: maxRows)
        }
    }

    /// Değişiklikleri tek işlemde uygular; yeniden denemez.
    func transaction(_ statements: [String], check: @Sendable (Int, SQLResult) throws -> Void = { _, _ in }) async throws {
        try await connection().transaction(statements, check: check)
    }

    /// Satır sayımı yan bağlantıda yapılır ki büyük tablolarda gezinmeyi bekletmesin. Yenisi başlarken öncekini durdurur.
    func count(_ sql: String) async throws -> Int {
        var alive = false
        if let side { alive = await side.isAlive() }
        if !alive {
            guard let target, state == .connected else { throw SQLError.broken("Bağlantı kapalı.") }
            let new = try await MySQLConnection.open(target)
            if let old = side { await old.close() }
            side = new
        }
        guard let side else { throw SQLError.broken("Bağlantı kapalı.") }
        await side.interrupt()
        return Int(try await side.query(sql).first?.first ?? "") ?? 0
    }

    /// Sorgu sekmeleri ve aktarımlar için ayrı bir bağlantı; kapatmak alanın işidir.
    func connect(database: String = "") async throws -> MySQLConnection {
        guard var t = target, state == .connected else { throw SQLError.broken("Bağlantı kapalı.") }
        t.database = database
        return try await MySQLConnection.open(t)
    }

    // MARK: Nesneler

    private func readDatabases() async throws {
        guard let main else { return }
        let names = try await main.query("SHOW DATABASES").first?.rows.compactMap { $0.first.flatMap(SQLResult.string) } ?? []
        let old = Dictionary(uniqueKeysWithValues: databases.map { ($0.name, $0) })
        databases = names.sorted { (SQLDatabase.system.contains($0.lowercased()) ? 1 : 0, $0.lowercased()) < (SQLDatabase.system.contains($1.lowercased()) ? 1 : 0, $1.lowercased()) }
            .map { old[$0] ?? SQLDatabase(name: $0) }
    }

    /// Veritabanı listesini ve açık olanların tablolarını yeniden okur.
    func refresh() {
        guard state == .connected, !isLoadingDatabases else { return }
        isLoadingDatabases = true
        Task {
            defer { isLoadingDatabases = false }
            do {
                _ = try await connection()
                try await readDatabases()
                for d in databases where d.isExpanded { await loadTables(d) }
            } catch { notice = error.localizedDescription }
        }
    }

    func database(_ name: String) -> SQLDatabase? { databases.first { $0.name == name } }

    func toggle(_ d: SQLDatabase) {
        d.isExpanded.toggle()
        if d.isExpanded, d.tables == nil { Task { await loadTables(d) } }
    }

    func loadTables(_ d: SQLDatabase) async {
        guard !d.isLoading else { return }
        d.isLoading = true
        defer { d.isLoading = false }
        do {
            let r = try await run("SHOW FULL TABLES FROM \(SQLText.id(d.name))").first
            d.tables = (r?.rows ?? []).compactMap { row in
                guard let name = row.first.flatMap(SQLResult.string) else { return nil }
                return SQLTable(name: name, isView: row.count > 1 && SQLResult.string(row[1])?.uppercased().contains("VIEW") == true)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            d.problem = nil
            if !d.isSystem, let names = try? await run("SELECT DISTINCT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = \(SQLText.quote(d.name, backslash: usesBackslash)) LIMIT 5000").first {
                d.words = names.rows.compactMap { $0.first.flatMap(SQLResult.string) }
            }
        } catch {
            d.tables = d.tables ?? []
            d.problem = error.localizedDescription
        }
    }

    /// Şema değiştiren bir ifadeden sonra: veritabanı listesi ve tabloları tazelenir.
    func schemaChanged(in database: String = "") { Task { await reloadSchema(in: database) } }

    func reloadSchema(in database: String = "") async {
        try? await readDatabases()
        for d in databases where d.tables != nil && (database.isEmpty || d.name == database || d.isExpanded) { await loadTables(d) }
    }

    // MARK: Sekmeler

    func open(_ table: SQLTable, in database: String, mode: SQLTablePane.Mode = .data) {
        if let old = panes.first(where: { $0.table?.database == database && $0.table?.table == table.name }) {
            selected = old.id
            old.table?.mode = mode
            return
        }
        let pane = SQLTablePane(session: self, database: database, table: table.name, isView: table.isView)
        pane.mode = mode
        panes.append(.table(pane))
        selected = pane.id
        pane.open()
    }

    @discardableResult
    func newQuery(database: String = "", text: String = "") -> SQLQueryPane {
        queryCount += 1
        let fallback = activePane?.database ?? databases.first { $0.isExpanded && !$0.isSystem }?.name ?? server.database
        let pane = SQLQueryPane(session: self, number: queryCount, database: database.isEmpty ? fallback : database, text: text)
        panes.append(.query(pane))
        selected = pane.id
        return pane
    }

    func open(_ saved: SQLQuery) {
        if let old = panes.first(where: { $0.query?.savedID == saved.id }) { return selected = old.id }
        newQuery(database: saved.database).load(saved)
    }

    func close(_ pane: SQLPane) {
        guard let i = panes.firstIndex(where: { $0.id == pane.id }) else { return }
        pane.closed()
        panes.remove(at: i)
        if selected == pane.id { selected = panes.isEmpty ? nil : panes[min(i, panes.count - 1)].id }
    }

    func move(_ id: SQLPane.ID, before other: SQLPane.ID) {
        guard id != other, let from = panes.firstIndex(where: { $0.id == id }), let to = panes.firstIndex(where: { $0.id == other }) else { return }
        panes.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
    }

    // MARK: Nesne işlemleri

    /// Şemayı değiştiren tek bir ifade çalıştırır, listeyi tazeler. Başarılıysa true.
    @discardableResult
    func change(_ sql: String, in database: String = "") async -> Bool {
        do {
            _ = try await run(sql)
            await reloadSchema(in: database)
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    func drop(_ table: SQLTable, in database: String) async {
        guard await change("DROP \(table.isView ? "VIEW" : "TABLE") \(SQLText.id(database, table.name))", in: database) else { return }
        for p in panes where p.table?.database == database && p.table?.table == table.name { close(p) }
    }

    func truncate(_ table: SQLTable, in database: String) async {
        guard await change("TRUNCATE TABLE \(SQLText.id(database, table.name))", in: database) else { return }
        for p in panes where p.table?.database == database && p.table?.table == table.name { p.table?.reload() }
    }

    func rename(_ table: SQLTable, in database: String, to new: String) async {
        guard await change("RENAME TABLE \(SQLText.id(database, table.name)) TO \(SQLText.id(database, new))", in: database) else { return }
        for p in panes where p.table?.database == database && p.table?.table == table.name { close(p) }
    }

    func dropDatabase(_ name: String) async {
        guard await change("DROP DATABASE \(SQLText.id(name))") else { return }
        for p in panes where p.table?.database == name { close(p) }
    }
}

/// Çalışma alanındaki bir iç sekme.
enum SQLPane: Identifiable {
    case table(SQLTablePane), query(SQLQueryPane)

    var id: UUID { switch self { case .table(let p): p.id; case .query(let p): p.id } }
    var table: SQLTablePane? { if case .table(let p) = self { p } else { nil } }
    var query: SQLQueryPane? { if case .query(let p) = self { p } else { nil } }
    var title: String { switch self { case .table(let p): p.table; case .query(let p): p.title } }
    var symbol: String { switch self { case .table(let p): p.isView ? "eye" : "tablecells"; case .query: "text.alignleft" } }
    var database: String { switch self { case .table(let p): p.database; case .query(let p): p.database } }
    var isDirty: Bool { switch self { case .table(let p): p.grid.hasChanges; case .query(let p): p.isDirty } }

    func closed() { if case .query(let p) = self { p.closed() } }
    func disconnected() { if case .query(let p) = self { p.disconnected() } }
    func reconnected() { if case .table(let p) = self, !p.grid.hasChanges { p.reload() } }
}
