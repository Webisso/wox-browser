import Foundation
import Network

/// Bağlanılacak yer ve giriş bilgisi.
nonisolated struct SQLTarget: Sendable, Equatable {
    /// `preferred`: sunucu destekliyorsa şifreler. `verified`: sertifikayı da denetler.
    enum TLS: String, Codable, Sendable, CaseIterable { case preferred, required, verified, off }

    var host = ""
    var port = 3306
    var user = ""
    var password = ""
    var database = ""
    var tls = TLS.preferred
    /// Sertifikada aranacak ad; SSH tünelinde bağlanılan adres 127.0.0.1 olduğu için ayrı tutulur.
    var serverName = ""
}

/// TLS'ten önceki açık konuşma: sunucunun selamını okur, gerekiyorsa şifrelemeyi başlatır.
/// MySQL önce açık konuşup sonra aynı bağlantıyı şifrelediği için araya bu katman girer.
nonisolated final class MySQLPrelude: NWProtocolFramerImplementation {
    /// Bağlantıyı kuranla bu katmanın paylaştığı bilgi. Hazır olana dek yalnızca bağlantının kuyruğunda yazılır.
    final class Box: @unchecked Sendable {
        let target: SQLTarget
        let queue: DispatchQueue
        var greeting: MySQLGreeting?
        var usesTLS = false
        var problem: SQLError?
        init(target: SQLTarget, queue: DispatchQueue) {
            self.target = target
            self.queue = queue
        }
    }

    static let label = "wox-mysql"
    static let definition = NWProtocolFramer.Definition(implementation: MySQLPrelude.self)
    static let boxKey = "kutu"

    private var box: Box?
    private var length: Int?

    init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        box = framer.options[Self.boxKey] as? Box
        return .willMarkReady
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        guard let box, box.greeting == nil, box.problem == nil else { return 0 }
        if length == nil {
            _ = framer.parseInput(minimumIncompleteLength: 4, maximumLength: 4) { bytes, _ in
                guard let bytes, bytes.count == 4 else { return 0 }
                self.length = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16
                return 4
            }
        }
        guard let length else { return 4 }
        var payload: [UInt8]?
        _ = framer.parseInput(minimumIncompleteLength: length, maximumLength: length) { bytes, _ in
            guard let bytes, bytes.count == length else { return 0 }
            payload = Array(bytes)
            return length
        }
        guard let payload else { return length }
        do {
            let greeting = try MySQLGreeting(payload)
            let mode = box.target.tls
            if mode != .off, greeting.capabilities & MySQLFlag.ssl != 0 {
                let request = MySQLGreeting.sslRequest(flags: greeting.flags(database: box.target.database, tls: true))
                framer.writeOutput(data: Data([UInt8(request.count), 0, 0, 1] + request))
                try framer.prependApplicationProtocol(options: Self.tls(box))
                box.usesTLS = true
            } else if mode == .required || mode == .verified {
                throw SQLError.broken("Sunucu şifreli bağlantıyı (TLS) desteklemiyor. Sunucu ayarlarında TLS'i “Kapalı” ya da “Varsa kullan” yapabilirsin.")
            }
            box.greeting = greeting
        } catch {
            box.problem = error as? SQLError ?? .broken(error.localizedDescription)
            framer.markFailed(error: nil)
            return 0
        }
        // Önce aradan çekiliriz: TLS, hazır olur olmaz ilk paketini bu katmandan geçirir.
        framer.passThroughInput()
        framer.passThroughOutput()
        framer.markReady()
        return 0
    }

    private static func tls(_ box: Box) -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options(), security = options.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        if box.target.tls == .verified {
            let name = box.target.serverName.isEmpty ? box.target.host : box.target.serverName
            sec_protocol_options_set_tls_server_name(security, name)
        } else {
            // Veritabanı sunucularının sertifikası çoğunlukla kendinden imzalıdır; bağlantı şifrelenir ama kimlik denetlenmez.
            sec_protocol_options_set_verify_block(security, { _, _, done in done(true) }, box.queue)
        }
        return options
    }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {
        try? framer.writeOutputNoCopy(length: messageLength)
    }
    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}

/// Bir MySQL ya da MariaDB bağlantısı. Komutlar sırayla çalışır; aynı anda yalnızca biri yürür.
actor MySQLConnection {
    nonisolated let target: SQLTarget
    nonisolated let greeting: MySQLGreeting
    /// Bağlantı şifreli mi?
    nonisolated let isSecure: Bool

    private nonisolated let connection: NWConnection
    private var buffer: [UInt8] = []
    private var head = 0
    private var sequence: UInt8 = 0
    private(set) var isOpen = true
    private var status: UInt16 = 0
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// Yürüyen sorguyu durdurmak için açılan yan bağlantı.
    private var killer: Task<Void, Never>?
    private var lastUsed = ContinuousClock.now

    private init(target: SQLTarget, connection: NWConnection, box: MySQLPrelude.Box) throws {
        guard let greeting = box.greeting else { throw SQLError.garbled }
        self.target = target
        self.connection = connection
        self.greeting = greeting
        isSecure = box.usesTLS
    }

    deinit { connection.cancel() }

    // MARK: Bağlanma

    /// Bağlanır ve giriş yapar. Eski sunucu şifrelemede takılırsa ve şifreleme zorunlu değilse şifresiz dener.
    static func open(_ target: SQLTarget, timeout: Double = 15) async throws -> MySQLConnection {
        do { return try await attempt(target, timeout) } catch let e as SQLError where e.isTLS && target.tls == .preferred {
            var plain = target
            plain.tls = .off
            return try await attempt(plain, timeout)
        }
    }

    private final class Once: @unchecked Sendable { var isDone = false }

    private static func attempt(_ target: SQLTarget, _ timeout: Double) async throws -> MySQLConnection {
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: target.port)) else { throw SQLError.broken("Port geçerli değil.") }
        let queue = DispatchQueue(label: "wox-mysql")
        let box = MySQLPrelude.Box(target: target, queue: queue)
        let framer = NWProtocolFramer.Options(definition: MySQLPrelude.definition)
        framer[MySQLPrelude.boxKey] = box
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 60
        tcp.connectionTimeout = Int(timeout)
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.defaultProtocolStack.applicationProtocols.insert(framer, at: 0)
        let c = NWConnection(host: NWEndpoint.Host(target.host), port: port, using: parameters)
        let once = Once()
        do {
          try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
                let finish: @Sendable (Error?) -> Void = { error in
                    guard !once.isDone else { return }
                    once.isDone = true
                    if let error { c.cancel(); k.resume(throwing: error) } else { k.resume() }
                }
                c.stateUpdateHandler = { state in
                    switch state {
                    case .ready: finish(nil)
                    case .failed(let e), .waiting(let e): finish(box.problem ?? explain(e, duringTLS: box.usesTLS))
                    case .cancelled: finish(box.problem ?? SQLError.broken("Bağlantı kapandı."))
                    default: break
                    }
                }
                queue.asyncAfter(deadline: .now() + timeout) { finish(SQLError.broken("Sunucu yanıt vermedi. Adresi, portu ve güvenlik duvarını denetle.")) }
                c.start(queue: queue)
            }
          } onCancel: { queue.async { if !once.isDone { c.cancel() } } }
        } catch {
            try Task.checkCancellation()
            throw error
        }
        c.stateUpdateHandler = nil
        let new = try MySQLConnection(target: target, connection: c, box: box)
        do { try await new.logIn() } catch {
            await new.close()
            throw error
        }
        return new
    }

    private static func explain(_ error: NWError, duringTLS: Bool = false) -> SQLError {
        if duringTLS {
            var e = SQLError.broken("Şifreli bağlantı (TLS) kurulamadı: \(error.localizedDescription)")
            e.isTLS = true
            return e
        }
        switch error {
        case .posix(.ECONNREFUSED): return .broken("Sunucu bu portta bağlantı kabul etmiyor. Portu ve sunucunun dışarıdan bağlantıya açık olduğunu denetle.")
        case .posix(.ETIMEDOUT): return .broken("Sunucu yanıt vermedi. Adresi, portu ve güvenlik duvarını denetle.")
        case .posix(.EHOSTUNREACH), .posix(.ENETUNREACH), .posix(.ENETDOWN): return .broken("Sunucuya ulaşılamıyor. Adresi ve ağ bağlantını denetle.")
        case .posix(.ECONNRESET), .posix(.EPIPE), .posix(.ENOTCONN): return .broken("Bağlantı koptu.")
        case .dns: return .broken("Sunucu adı bulunamadı.")
        case .tls:
            var e = SQLError.broken("Şifreli bağlantı (TLS) kurulamadı: \(error.localizedDescription)")
            e.isTLS = true
            return e
        default: return .broken("Bağlanılamadı: \(error.localizedDescription)")
        }
    }

    private func token(_ plugin: String, _ scramble: [UInt8]) throws -> [UInt8] {
        let password = target.password
        switch plugin {
        case MySQLAuth.native, "": return MySQLAuth.native(password, scramble)
        case MySQLAuth.sha2: return MySQLAuth.sha2(password, scramble)
        case MySQLAuth.sha256: return isSecure ? Array(password.utf8) + [0] : password.isEmpty ? [0] : [1]
        case MySQLAuth.clear:
            guard isSecure else { throw SQLError.broken("Sunucu şifreyi açık istiyor; bu yalnızca şifreli (TLS) bağlantıda gönderilir.") }
            return Array(password.utf8) + [0]
        default: throw SQLError.broken("Sunucunun istediği giriş yöntemi (\(plugin)) desteklenmiyor.")
        }
    }

    private func logIn() async throws {
        var plugin = greeting.plugin, scramble = greeting.scramble
        let flags = greeting.flags(database: target.database, tls: isSecure)
        sequence = isSecure ? 2 : 1
        try await send(MySQLGreeting.response(flags: flags, user: target.user, token: try token(plugin, scramble), database: target.database, plugin: plugin))
        while true {
            let p = try await packet()
            switch p.first {
            case 0x00:
                readOK(p)
                return
            case 0xFF:
                var e = MySQLPacket.error(p)
                e.isFatal = true
                throw e
            case 0xFE:
                // Sunucu başka bir giriş yöntemi istiyor.
                guard p.count > 1 else { throw SQLError.broken("Sunucu çok eski bir giriş yöntemi istiyor; desteklenmiyor.") }
                var r = PacketReader(p, at: 1)
                plugin = String(decoding: r.nul(), as: UTF8.self)
                scramble = Array(r.rest())
                if scramble.last == 0 { scramble.removeLast() }
                try await send(try token(plugin, scramble))
            case 0x01:
                let more = Array(p.dropFirst())
                if plugin == MySQLAuth.sha2, more == [3] { continue }       // şifre özeti sunucunun önbelleğinde bulundu
                if plugin == MySQLAuth.sha2, more == [4] {
                    if isSecure { try await send(Array(target.password.utf8) + [0]) } else {
                        try await send([2])     // açık anahtarı iste
                        let key = try await packet()
                        guard key.first == 0x01 else { throw key.first == 0xFF ? MySQLPacket.error(key) : SQLError.garbled }
                        try await send(try MySQLAuth.sealed(target.password, scramble, pem: String(decoding: key.dropFirst(), as: UTF8.self)))
                    }
                } else if plugin == MySQLAuth.sha256 {
                    try await send(try MySQLAuth.sealed(target.password, scramble, pem: String(decoding: more, as: UTF8.self)))
                } else { throw SQLError.garbled }
            default: throw SQLError.garbled
            }
        }
    }

    // MARK: Paketler

    private func fail(_ error: Error) -> Error {
        isOpen = false
        connection.cancel()
        if let e = error as? SQLError { return e }
        if let e = error as? NWError { return Self.explain(e) }
        return SQLError.broken(error.localizedDescription)
    }

    private func fill() async throws {
        let c = connection
        do {
            let data: Data = try await withCheckedThrowingContinuation { k in
                c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, _, error in
                    if let data, !data.isEmpty { k.resume(returning: data) } else { k.resume(throwing: error ?? SQLError.broken("Sunucu bağlantıyı kapattı.")) }
                }
            }
            buffer.append(contentsOf: data)
        } catch { throw fail(error) }
    }

    private func packet() async throws -> [UInt8] {
        var payload: [UInt8] = []
        while true {
            while buffer.count - head < 4 { try await fill() }
            let n = Int(buffer[head]) | Int(buffer[head + 1]) << 8 | Int(buffer[head + 2]) << 16
            sequence = buffer[head + 3] &+ 1
            while buffer.count - head < 4 + n { try await fill() }
            payload += buffer[(head + 4)..<(head + 4 + n)]
            head += 4 + n
            if head == buffer.count {
                buffer.removeAll(keepingCapacity: buffer.capacity < 4 << 20)
                head = 0
            } else if head > 1 << 20 {
                buffer.removeFirst(head)
                head = 0
            }
            // Tam 16 MB'lık parça, devamı var demektir.
            if n < 0xFF_FFFF { return payload }
        }
    }

    private func send(_ payload: [UInt8]) async throws {
        var out = [UInt8]()
        out.reserveCapacity(payload.count + 8)
        var at = 0
        while true {
            let n = min(payload.count - at, 0xFF_FFFF)
            out += [UInt8(n & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n >> 16 & 0xFF), sequence]
            sequence &+= 1
            out += payload[at..<(at + n)]
            at += n
            if n < 0xFF_FFFF { break }
        }
        let c = connection, data = Data(out)
        do {
            try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
                c.send(content: data, completion: .contentProcessed { error in
                    if let error { k.resume(throwing: error) } else { k.resume() }
                })
            }
        } catch { throw fail(error) }
    }

    private func readOK(_ p: [UInt8], into result: inout SQLResult) {
        var r = PacketReader(p, at: 1)
        result.affected = (try? r.lenenc()).flatMap(\.self) ?? 0
        result.insertID = (try? r.lenenc()).flatMap(\.self) ?? 0
        status = UInt16((try? r.int(2)) ?? 0)
        result.warnings = Int((try? r.int(2)) ?? 0)
        // Belgeler "paketin sonuna kadar" dese de sunucular bilgiyi uzunluk önekiyle yazar; önek varsa atılır.
        var tail = r
        let length = (try? tail.lenenc()).flatMap(\.self), text = tail.rest()
        result.info = String(decoding: length.map { Int($0) } == text.count ? text : r.rest(), as: UTF8.self)
    }

    private func readOK(_ p: [UInt8]) {
        var r = SQLResult()
        readOK(p, into: &r)
    }

    // MARK: Sıra

    private func enter() async throws {
        if isBusy { await withCheckedContinuation { waiters.append($0) } } else { isBusy = true }
        guard isOpen else {
            leave()
            throw SQLError.broken("Bağlantı kapalı.")
        }
        sequence = 0
    }

    private func leave() {
        lastUsed = .now
        if waiters.isEmpty { isBusy = false } else { waiters.removeFirst().resume() }
    }

    /// Komut bitince: geç kalan durdurma isteği sıradaki sorguyu kesmesin diye boş bir sorguyla karşılanır.
    private func settle() async {
        guard let k = killer else { return }
        await k.value
        killer = nil
        guard isOpen else { return }
        sequence = 0
        if (try? await send([3] + Array("DO 0".utf8))) != nil { _ = try? await packet() }
    }

    private func kill() {
        guard killer == nil, isOpen else { return }
        let target = target, id = greeting.threadID
        killer = Task.detached {
            guard let side = try? await MySQLConnection.open(target, timeout: 8) else { return }
            _ = try? await side.query("KILL QUERY \(id)")
            await side.close()
        }
    }

    /// Yürüyen sorguyu durdurur; bağlantı açık kalır. Sorgu "durduruldu" hatasıyla biter.
    nonisolated func cancel() { Task { await interrupt() } }
    /// Dönünce durdurma isteği yola çıkmıştır; ardından verilen sorgu öncekinin bitmesini bekler.
    func interrupt() { if isBusy { kill() } }

    // MARK: Komutlar

    /// Uzun süredir kullanılmadıysa sunucunun hâlâ orada olduğunu yoklar.
    func isAlive(idle: Duration = .seconds(20)) async -> Bool {
        guard isOpen else { return false }
        if !isBusy, ContinuousClock.now - lastUsed < idle { return true }
        do {
            try await enter()
            defer { leave() }
            try await send([0x0E])
            return try await packet().first == 0
        } catch { return false }
    }

    var usesBackslash: Bool { status & MySQLFlag.noBackslash == 0 }
    var isInTransaction: Bool { status & MySQLFlag.inTransaction != 0 }

    func close() async {
        guard isOpen else { return }
        isOpen = false
        if !isBusy {
            sequence = 0
            let c = connection
            c.send(content: Data([1, 0, 0, 0, 1]), completion: .contentProcessed { _ in c.cancel() })
        } else { connection.cancel() }
    }

    /// İfadeyi çalıştırır ve sonuçlarını bellekte toplar. `maxRows` aşılırsa sorgu durdurulur, sonuç kırpılmış sayılır.
    func query(_ sql: String, maxRows: Int = .max) async throws -> [SQLResult] { try await query(bytes: Array(sql.utf8), maxRows: maxRows) }

    /// Dosyadan okunan ifadeler UTF-8 olmayabilir; olduğu gibi gönderilir.
    func query(bytes: [UInt8], maxRows: Int = .max) async throws -> [SQLResult] {
        try await enter()
        do {
            let results = try await execute(bytes, maxRows: maxRows)
            await settle()
            leave()
            return results
        } catch {
            await settle()
            leave()
            throw error
        }
    }

    /// İfadelerin ya hepsi uygulanır ya hiçbiri. Araya başka sorgu giremez. `check` bir ifadenin sonucunu beğenmezse hata verir.
    func transaction(_ statements: [String], check: @Sendable (Int, SQLResult) throws -> Void = { _, _ in }) async throws {
        try await enter()
        do {
            _ = try await execute(Array("START TRANSACTION".utf8))
            for (i, sql) in statements.enumerated() {
                sequence = 0
                for r in try await execute(Array(sql.utf8)) { try check(i, r) }
            }
            sequence = 0
            _ = try await execute(Array("COMMIT".utf8))
            leave()
        } catch {
            if isOpen {
                sequence = 0
                _ = try? await execute(Array("ROLLBACK".utf8))
            }
            await settle()
            leave()
            throw error
        }
    }

    private func execute(_ bytes: [UInt8], maxRows: Int = .max) async throws -> [SQLResult] {
        var results: [SQLResult] = []
        try await send([3] + bytes)
        var more = true
        while more {
            var r = SQLResult()
            more = try await read(&r, onColumns: { _ in }) { row, result in
                if result.rows.count < maxRows { result.rows.append(row); return true }
                result.isTruncated = true
                return false
            }
            results.append(r)
        }
        return results
    }

    /// Satırları bellekte tutmadan teker teker verir; büyük dışa aktarmalar için. `row` hata verirse sorgu durdurulur.
    func stream(_ sql: String, columns: @Sendable ([SQLColumn]) throws -> Void, row: @Sendable ([SQLValue]) throws -> Void) async throws {
        try await enter()
        var failure: Error?
        do {
            try await send([3] + Array(sql.utf8))
            var more = true
            while more {
                var r = SQLResult()
                more = try await read(&r, onColumns: { if failure == nil { do { try columns($0) } catch { failure = error } } }) { cells, _ in
                    guard failure == nil else { return false }
                    do { try row(cells); return true } catch { failure = error; return false }
                }
            }
        } catch { if failure == nil { failure = error } }
        await settle()
        leave()
        if let failure { throw failure }
    }

    /// Bir sonucu okur; ardından başka sonuç geliyorsa true. `keep` false dönünce kalan satırlar alınmaz, sorgu durdurulur.
    private func read(_ result: inout SQLResult, onColumns: ([SQLColumn]) -> Void, keep: ([SQLValue], inout SQLResult) -> Bool) async throws -> Bool {
        let first = try await packet()
        switch first.first {
        case 0x00:
            readOK(first, into: &result)
            return status & MySQLFlag.moreResults != 0
        case 0xFF: throw MySQLPacket.error(first)
        case 0xFB:
            // LOAD DATA LOCAL: bu Mac'teki bir dosyayı ister; gönderilmez.
            try await send([])
            _ = try await packet()
            throw SQLError(message: "LOAD DATA LOCAL desteklenmiyor. Dosyayı içe aktarma penceresinden yükleyebilirsin.")
        case nil: throw fail(SQLError.garbled)
        default: break
        }
        do {
            var r = PacketReader(first)
            guard let count = try r.lenenc(), count < 65536 else { throw SQLError.garbled }
            for _ in 0..<count { result.columns.append(try MySQLPacket.column(try await packet())) }
            _ = try await packet()      // sütunların sonu
        } catch let e as SQLError where !e.isFatal { throw fail(SQLError.garbled) }
        onColumns(result.columns)
        let binary = result.columns.map(\.isBinary)
        var stopped = false
        while true {
            let p = try await packet()
            if p.first == 0xFE, p.count < 9 {
                var r = PacketReader(p, at: 1)
                result.warnings = Int((try? r.int(2)) ?? 0)
                status = UInt16((try? r.int(2)) ?? 0)
                return status & MySQLFlag.moreResults != 0
            }
            if p.first == 0xFF {
                let e = MySQLPacket.error(p)
                // Satır sınırı dolunca kendimiz durdurduk.
                if stopped, e.isInterrupted { return false }
                throw e
            }
            if stopped { continue }
            guard let row = try? MySQLPacket.row(p, result.columns, binary: binary) else { throw fail(SQLError.garbled) }
            if !keep(row, &result) {
                stopped = true
                kill()
            }
        }
    }
}
