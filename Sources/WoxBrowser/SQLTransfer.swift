import Foundation
import Observation

/// Süren bir dışa ya da içe aktarma; ilerlemesi pencerede gösterilir.
@Observable
final class SQLJob: Identifiable {
    enum State: Equatable { case running, done(String), failed(String) }
    typealias Report = @Sendable (Double?, String) -> Void

    let id = UUID()
    let title: String
    /// Dışa aktarılan dosya; bitince Finder'da gösterilebilir.
    let file: URL?
    private(set) var state = State.running
    /// 0…1; bilinmiyorsa nil.
    private(set) var progress: Double?
    private(set) var detail = ""
    @ObservationIgnored fileprivate var task: Task<Void, Never>?
    @ObservationIgnored fileprivate var connection: MySQLConnection?

    init(title: String, file: URL? = nil) {
        self.title = title
        self.file = file
    }

    var report: Report { { [weak self] p, d in Task { @MainActor in self?.update(p, d) } } }

    private func update(_ p: Double?, _ d: String) {
        guard state == .running else { return }
        progress = p
        detail = d
    }

    fileprivate func finish(_ new: State) {
        state = new
        if case .done = new { progress = 1 }
    }

    func cancel() {
        guard state == .running else { return }
        task?.cancel()
        connection?.cancel()
    }
}

nonisolated struct SQLExportOptions: Sendable, Equatable {
    enum Format: String, CaseIterable, Sendable {
        case csv, json, sql
        var title: String { switch self { case .csv: "CSV"; case .json: "JSON"; case .sql: "SQL" } }
    }
    var format = Format.csv
    /// CSV ayırıcısı.
    var delimiter = ","
    var header = true
    /// Excel'in Türkçe harfleri doğru açması için dosyanın başına UTF-8 imi konur.
    var excel = false
    /// SQL: tablo tanımı da yazılsın.
    var structure = true
    /// SQL: tanımdan önce var olan tablo silinsin.
    var drop = false
    /// Veritabanı dökümünde satırlar da yazılsın.
    var data = true
}

/// Satırları seçilen biçimde dosyaya yazar. Aynı anda tek yerden kullanılır.
nonisolated final class SQLExporter: @unchecked Sendable {
    let options: SQLExportOptions
    private let handle: FileHandle
    private var buffer = Data()
    private var columns: [SQLColumn] = []
    private var table = ""
    private var pending: [String] = [], pendingSize = 0
    private(set) var rows = 0
    private var tableRows = 0

    init(url: URL, options: SQLExportOptions) throws {
        self.options = options
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw SQLError(message: "Dosya oluşturulamadı: \(url.lastPathComponent)") }
        handle = try FileHandle(forWritingTo: url)
        if options.format == .csv, options.excel { buffer.append(contentsOf: [0xEF, 0xBB, 0xBF]) }
    }

    func write(_ text: String) throws {
        buffer.append(contentsOf: text.utf8)
        if buffer.count > 1 << 20 { try flush() }
    }

    private func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    /// Bir tablonun (ya da sonucun) satırları başlıyor. `table`: SQL'de INSERT'in yazılacağı ad.
    func begin(table: String, columns: [SQLColumn]) throws {
        self.table = table
        self.columns = columns
        tableRows = 0
        switch options.format {
        case .csv: if options.header { try write(columns.map { SQLText.csv($0.name, delimiter: Character(options.delimiter)) }.joined(separator: options.delimiter) + "\r\n") }
        case .json: try write("[")
        case .sql: break
        }
    }

    func row(_ cells: [SQLValue]) throws {
        switch options.format {
        case .csv:
            let d = Character(options.delimiter)
            try write(cells.map { v in
                switch v {
                case .null: ""
                case .text(let s): s.isEmpty ? "\"\"" : SQLText.csv(s, delimiter: d)
                case .bytes(let b): b.isEmpty ? "\"\"" : "0x" + SQLValue.hex(b)
                }
            }.joined(separator: options.delimiter) + "\r\n")
        case .json:
            let fields = zip(columns, cells).map { c, v in
                let value = switch v {
                case .null: "null"
                case .text(let s): c.isNumeric && c.type != SQLColumn.bit && SQLText.isNumber(s, json: true) ? s : SQLText.json(s)
                case .bytes(let b): SQLText.json(b.base64EncodedString())
                }
                return SQLText.json(c.name) + ": " + value
            }
            try write((tableRows == 0 ? "\n  {" : ",\n  {") + fields.joined(separator: ", ") + "}")
        case .sql:
            let tuple = "(" + zip(columns, cells).map { SQLText.literal($1, numeric: $0.isNumeric) }.joined(separator: ", ") + ")"
            pending.append(tuple)
            pendingSize += tuple.utf8.count
            if pending.count >= 500 || pendingSize > 256 << 10 { try insert() }
        }
        rows += 1
        tableRows += 1
    }

    private func insert() throws {
        guard !pending.isEmpty else { return }
        try write("INSERT INTO \(table) (\(columns.map { SQLText.id($0.name) }.joined(separator: ", "))) VALUES\n" + pending.joined(separator: ",\n") + ";\n")
        pending = []
        pendingSize = 0
    }

    func end() throws {
        switch options.format {
        case .csv: break
        case .json: try write(tableRows == 0 ? "]\n" : "\n]\n")
        case .sql: try insert()
        }
    }

    func close() throws {
        try flush()
        try handle.close()
    }
}

/// İçe aktarılacak dosyanın ilk bakışı: sütun başlıkları ve birkaç satır.
nonisolated struct SQLImportPreview: Sendable, Equatable {
    var isJSON = false
    var delimiter: UInt8 = UInt8(ascii: ",")
    /// İlk satır (CSV) ya da alan adları (JSON).
    var first: [String] = []
    var sample: [[String?]] = []
}

nonisolated struct SQLImportPlan: Sendable, Equatable {
    var url: URL
    var isJSON = false
    var delimiter: UInt8 = UInt8(ascii: ",")
    /// CSV'nin ilk satırı başlıktır; veri sayılmaz.
    var hasHeader = true
    /// Tablo sütunu ← dosyadaki sütunun sırası.
    var mapping: [String: Int] = [:]
    /// Boş hücreler NULL yazılır; kapalıysa boş yazı.
    var emptyIsNull = true
    /// Önce tablodaki bütün satırlar silinir.
    var replaces = false
}

/// Dosyaya yazma ve dosyadan okuma işleri; arayüzü bekletmeden çalışır.
nonisolated enum SQLTransfer {
    /// Saniyede birkaç kezden sık bildirmez.
    final class Pace: @unchecked Sendable {
        private var last = ContinuousClock.now - .seconds(1)
        func isDue() -> Bool {
            guard ContinuousClock.now - last > .milliseconds(120) else { return false }
            last = .now
            return true
        }
    }

    // MARK: Dışa aktarma

    /// Bellekteki satırları (sorgu sonucu, seçili satırlar) yazar.
    @concurrent static func export(columns: [SQLColumn], rows: [[SQLValue]], table: String, to url: URL, options: SQLExportOptions) async throws -> Int {
        let out = try SQLExporter(url: url, options: options)
        try out.begin(table: SQLText.id(table), columns: columns)
        for r in rows { try out.row(r) }
        try out.end()
        try out.close()
        return out.rows
    }

    private static func createStatement(_ c: MySQLConnection, _ kind: String, _ name: String) async throws -> String? {
        try await c.query("SHOW CREATE \(kind) \(name)").first?.rows.first.flatMap { row in
            // Tanım, adı "Create …" ya da "SQL Original Statement" olan sütundadır.
            row.indices.dropFirst().compactMap { SQLResult.string(row[$0]) }.first { $0.uppercased().hasPrefix("CREATE") }
        }
    }

    /// Bir tabloyu (ya da süzülmüş bölümünü) satır satır okuyup yazar.
    @concurrent static func exportTable(_ c: MySQLConnection, database: String, table: String, isView: Bool, clause: String, to url: URL,
                                        options: SQLExportOptions, report: @escaping SQLJob.Report) async throws -> Int {
        let out = try SQLExporter(url: url, options: options)
        let name = SQLText.id(database, table)
        if options.format == .sql, options.structure, !isView, let ddl = try await createStatement(c, "TABLE", name) {
            if options.drop { try out.write("DROP TABLE IF EXISTS \(SQLText.id(table));\n") }
            try out.write(ddl + ";\n\n")
        }
        let pace = Pace()
        try await c.stream("SELECT * FROM \(name)\(clause)", columns: { try out.begin(table: SQLText.id(table), columns: $0) }, row: {
            try out.row($0)
            if out.rows % 500 == 0 {
                try Task.checkCancellation()
                if pace.isDue() { report(nil, "\(SQLText.count(out.rows)) satır") }
            }
        })
        try out.end()
        try out.close()
        return out.rows
    }

    /// Veritabanının dökümü: tablolar, verileri, görünümler, tetikleyiciler ve yordamlar.
    @concurrent static func exportDatabase(_ c: MySQLConnection, database: String, to url: URL, options: SQLExportOptions, report: @escaping SQLJob.Report) async throws -> (tables: Int, rows: Int) {
        var o = options
        o.format = .sql
        let out = try SQLExporter(url: url, options: o)
        let db = SQLText.id(database), pace = Pace()
        try out.write("-- WoxBrowser veritabanı dökümü\n-- Veritabanı: \(database)\n-- Sunucu: \(c.greeting.product)\n-- Tarih: \(Date.now.formatted(.iso8601))\n\nSET NAMES utf8mb4;\nSET FOREIGN_KEY_CHECKS = 0;\n\n")
        let all = try await c.query("SHOW FULL TABLES FROM \(db)").first?.rows ?? []
        func names(_ view: Bool) -> [String] {
            all.compactMap { r in
                guard let n = r.first.flatMap(SQLResult.string) else { return nil }
                return (r.count > 1 && SQLResult.string(r[1])?.uppercased().contains("VIEW") == true) == view ? n : nil
            }
        }
        let tables = names(false), views = names(true)
        for (i, t) in tables.enumerated() {
            try Task.checkCancellation()
            let name = SQLText.id(database, t), short = SQLText.id(t)
            try out.write("-- Tablo: \(t)\nDROP TABLE IF EXISTS \(short);\n")
            if let ddl = try await createStatement(c, "TABLE", name) { try out.write(ddl + ";\n\n") }
            guard o.data else { continue }
            let before = out.rows
            try await c.stream("SELECT * FROM \(name)", columns: { try out.begin(table: short, columns: $0) }, row: {
                try out.row($0)
                if out.rows % 500 == 0 {
                    try Task.checkCancellation()
                    if pace.isDue() { report(Double(i) / Double(max(tables.count, 1)), "\(t): \(SQLText.count(out.rows - before)) satır") }
                }
            })
            try out.end()
            try out.write("\n")
        }
        for v in views {
            try Task.checkCancellation()
            guard let ddl = try await createStatement(c, "VIEW", SQLText.id(database, v)) else { continue }
            try out.write("-- Görünüm: \(v)\nDROP VIEW IF EXISTS \(SQLText.id(v));\n\(ddl);\n\n")
        }
        // Gövdelerinde noktalı virgül bulunduğu için ayırıcı geçici olarak değiştirilir.
        var bodies: [String] = []
        for r in (try? await c.query("SHOW TRIGGERS FROM \(db)").first)?.strings("Trigger") ?? [] {
            if let r, let ddl = try? await createStatement(c, "TRIGGER", SQLText.id(database, r)) { bodies.append("DROP TRIGGER IF EXISTS \(SQLText.id(r));;\n\(ddl);;") }
        }
        let routines = try? await c.query("SELECT ROUTINE_NAME, ROUTINE_TYPE FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA = \(SQLText.quote(database, backslash: await c.usesBackslash))").first
        for r in routines?.rows ?? [] {
            guard let n = SQLResult.string(r[0]), let kind = SQLResult.string(r[1]), ["PROCEDURE", "FUNCTION"].contains(kind),
                  let ddl = try? await createStatement(c, kind, SQLText.id(database, n)) else { continue }
            bodies.append("DROP \(kind) IF EXISTS \(SQLText.id(n));;\n\(ddl);;")
        }
        if !bodies.isEmpty { try out.write("DELIMITER ;;\n" + bodies.joined(separator: "\n") + "\nDELIMITER ;\n\n") }
        try out.write("SET FOREIGN_KEY_CHECKS = 1;\n")
        try out.close()
        return (tables.count + views.count, out.rows)
    }

    // MARK: SQL dosyası çalıştırma

    /// Dosyadaki ifadeleri sırayla çalıştırır; dosya belleğe alınmaz. Dönen: çalışan ifade sayısı ve atlanan hatalar.
    @concurrent static func runFile(_ c: MySQLConnection, url: URL, stopsOnError: Bool, report: @escaping SQLJob.Report) async throws -> (count: Int, errors: [String]) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = max((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 1, 1)
        var splitter = SQLSplitter(), count = 0, errors: [String] = []
        let pace = Pace()
        func run(_ s: SQLSplitter.Statement) async throws {
            try Task.checkCancellation()
            do {
                _ = try await c.query(bytes: s.bytes, maxRows: 1000)
                count += 1
            } catch let e as SQLError where !e.isFatal && !e.isInterrupted {
                let head = String(s.text.prefix(160)).replacing("\n", with: " ")
                if stopsOnError { throw SQLError(code: e.code, message: "\(count + 1). ifadede durdu: \(e.message)\n\n\(head)…") }
                if errors.count < 20 { errors.append("\(e.message): \(head)") }
            }
            if pace.isDue() { report(Double(splitter.consumed) / Double(size), "\(SQLText.count(count)) ifade çalıştı") }
        }
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            for s in splitter.feed(chunk) { try await run(s) }
        }
        for s in splitter.finish() { try await run(s) }
        return (count, errors)
    }

    // MARK: CSV ve JSON

    private static func text(_ any: Any) -> String? {
        switch any {
        case is NSNull: nil
        case let s as String: s
        case let n as NSNumber: CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "1" : "0") : n.stringValue
        default: (try? JSONSerialization.data(withJSONObject: any, options: [.withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    /// JSON dosyasındaki nesne dizisi; dizi tek bir anahtarın altındaysa o.
    private static func objects(_ url: URL) throws -> [[String: Any]] {
        let any = try JSONSerialization.jsonObject(with: Data(contentsOf: url, options: .mappedIfSafe))
        if let list = any as? [[String: Any]] { return list }
        if let d = any as? [String: Any], let list = d.values.compactMap({ $0 as? [[String: Any]] }).first { return list }
        throw SQLError(message: "Bu JSON dosyasında nesnelerden oluşan bir dizi yok. Beklenen: [{\"sütun\": değer, …}, …]")
    }

    private static func keys(_ list: [[String: Any]]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for o in list.prefix(500) { for k in o.keys.sorted() where seen.insert(k).inserted { out.append(k) } }
        return out
    }

    /// `delimiter` verilmezse ayırıcı dosyadan tahmin edilir.
    @concurrent static func preview(_ url: URL, delimiter: UInt8? = nil) async throws -> SQLImportPreview {
        if url.pathExtension.lowercased() == "json" {
            let list = try objects(url), names = keys(list)
            return SQLImportPreview(isJSON: true, first: names, sample: list.prefix(5).map { o in names.map { o[$0].flatMap(text) } })
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: 256 << 10) ?? Data()
        var parser = CSVParser(delimiter: delimiter ?? CSVParser.detect(head))
        var rows = parser.feed(head)
        if rows.count < 6 { rows += parser.finish() }
        guard let first = rows.first else { throw SQLError(message: "Dosya boş.") }
        return SQLImportPreview(delimiter: parser.delimiter, first: first.map { $0 ?? "" }, sample: Array(rows.dropFirst().prefix(5)))
    }

    /// Satırları tabloya tek işlemde ekler; biri tutmazsa hiçbiri eklenmez.
    @concurrent static func importRows(_ c: MySQLConnection, table: String, plan: SQLImportPlan, report: @escaping SQLJob.Report) async throws -> Int {
        let columns = plan.mapping.keys.sorted(), sources = columns.map { plan.mapping[$0] ?? 0 }
        guard !columns.isEmpty else { throw SQLError(message: "Hiçbir sütun eşleştirilmedi.") }
        let backslash = await c.usesBackslash
        let head = "INSERT INTO \(table) (\(columns.map(SQLText.id).joined(separator: ", "))) VALUES "
        var done = 0
        let pace = Pace()
        func insert(_ rows: [[String?]]) async throws {
            guard !rows.isEmpty else { return }
            try Task.checkCancellation()
            let tuples = rows.map { r in
                "(" + sources.map { i in
                    guard i < r.count, let v = r[i] else { return plan.emptyIsNull ? "NULL" : "''" }
                    return SQLText.quote(v, backslash: backslash)
                }.joined(separator: ", ") + ")"
            }
            do { _ = try await c.query(head + tuples.joined(separator: ", ")) } catch let e as SQLError {
                throw SQLError(code: e.code, message: "\(SQLText.count(done + 1))–\(SQLText.count(done + rows.count)). satırlar arasında hata: \(e.message)\nHiçbir satır eklenmedi.", isFatal: e.isFatal)
            }
            done += rows.count
        }
        _ = try await c.query("START TRANSACTION")
        do {
            if plan.replaces { _ = try await c.query("DELETE FROM \(table)") }
            if plan.isJSON {
                let list = try objects(plan.url), names = keys(list)
                var batch: [[String?]] = []
                for o in list {
                    batch.append(names.map { o[$0].flatMap(text) })
                    if batch.count == 500 {
                        try await insert(batch)
                        batch = []
                        if pace.isDue() { report(Double(done) / Double(max(list.count, 1)), "\(SQLText.count(done)) satır") }
                    }
                }
                try await insert(batch)
            } else {
                let handle = try FileHandle(forReadingFrom: plan.url)
                defer { try? handle.close() }
                let size = max((try? FileManager.default.attributesOfItem(atPath: plan.url.path)[.size] as? Int) ?? 1, 1)
                var parser = CSVParser(delimiter: plan.delimiter), skips = plan.hasHeader, read = 0, batch: [[String?]] = []
                func take(_ rows: [[String?]]) async throws {
                    var rows = rows[...]
                    if skips, !rows.isEmpty { rows = rows.dropFirst(); skips = false }
                    batch += rows
                    while batch.count >= 500 {
                        try await insert(Array(batch.prefix(500)))
                        batch.removeFirst(500)
                    }
                    if pace.isDue() { report(Double(read) / Double(size), "\(SQLText.count(done)) satır") }
                }
                while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                    read += chunk.count
                    try await take(parser.feed(chunk))
                }
                try await take(parser.finish())
                try await insert(batch)
            }
            _ = try await c.query("COMMIT")
        } catch {
            if await c.isOpen { _ = try? await c.query("ROLLBACK") }
            throw error
        }
        return done
    }
}

extension SQLSession {
    /// İşi kendi bağlantısında başlatır ve ilerleme penceresini açar. `work` bitince kısa bir özet döndürür.
    func startJob(_ title: String, database: String = "", file: URL? = nil, then: @escaping () -> Void = {},
                  _ work: @escaping @Sendable (MySQLConnection, @escaping SQLJob.Report) async throws -> String) {
        guard job == nil || job?.state != .running else { return }
        let new = SQLJob(title: title, file: file)
        job = new
        new.task = Task {
            do {
                let c = try await connect(database: database)
                new.connection = c
                do {
                    let summary = try await work(c, new.report)
                    new.finish(.done(summary))
                } catch {
                    new.finish(.failed(Task.isCancelled || (error as? SQLError)?.isInterrupted == true || error is CancellationError ? "Durduruldu." : error.localizedDescription))
                    // Yarım kalan dosya işe yaramaz.
                    if let file { try? FileManager.default.removeItem(at: file) }
                }
                await c.close()
            } catch { new.finish(.failed(error.localizedDescription)) }
            new.connection = nil
            then()
        }
    }
}
