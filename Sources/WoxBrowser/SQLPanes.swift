import AppKit
import Observation

/// Tablodaki bir satır ve üzerinde bekleyen değişiklik.
nonisolated struct SQLRow: Sendable, Equatable {
    var cells: [SQLValue]
    /// Sunucudaki hâli; yeni eklenen satırda nil.
    var original: [SQLValue]?
    var isDeleted = false
    /// Elle değer verilen sütunlar.
    var touched: Set<Int> = []

    var isNew: Bool { original == nil }
    var isChanged: Bool { isNew || isDeleted || !touched.isEmpty }
}

/// Bir veri tablosunun içeriği: sonuç, seçim ve henüz uygulanmamış düzenlemeler.
@Observable
final class SQLGridData {
    private(set) var columns: [SQLColumn] = []
    private(set) var rows: [SQLRow] = []
    /// Satırlar ya da hücreler değişince artar; görünüm buna bakarak yenilenir.
    private(set) var revision = 0
    /// Sütunlar değişince artar.
    private(set) var layout = 0
    /// Her yeni sonuçta artar; görünüm başa kaydırır.
    private(set) var loads = 0
    var selection = IndexSet()
    var isEditable = false
    /// Ekrandaki tablo buraya bağlanır: yazılmakta olan hücreyi işler. Düğmeler odağı almadığından (Uygula, Satır Ekle,
    /// sayfa değiştirme) yazılan değer yarım kalmasın diye satırları değiştiren her işten önce çağrılır.
    @ObservationIgnored var finishEditing: () -> Void = {}
    /// İlk satırın tablodaki sırası (sayfalama).
    private(set) var offset = 0
    /// Yerelde sıralanan sütun (sorgu sonuçları).
    private(set) var localSort: (column: Int, ascending: Bool)?

    var hasChanges: Bool { rows.contains(where: \.isChanged) }
    var changeCount: Int { rows.reduce(0) { $0 + ($1.isNew || $1.isDeleted ? 1 : $1.touched.count) } }

    func show(_ result: SQLResult, offset: Int = 0) {
        if result.columns != columns {
            columns = result.columns
            layout += 1
        }
        rows = result.rows.map { SQLRow(cells: $0, original: $0) }
        selection = []
        localSort = nil
        self.offset = offset
        loads += 1
        revision += 1
    }

    func set(_ value: SQLValue, row: Int, column: Int) {
        guard rows.indices.contains(row), columns.indices.contains(column), !rows[row].isDeleted else { return }
        rows[row].cells[column] = value
        if let old = rows[row].original, old[column] == value { rows[row].touched.remove(column) } else { rows[row].touched.insert(column) }
        revision += 1
    }

    /// Sona boş bir satır ekler; değer verilmeyen sütunlar tablonun varsayılanını alır.
    @discardableResult
    func addRow(copying source: Int? = nil) -> Int {
        finishEditing()
        var new = SQLRow(cells: [SQLValue](repeating: .null, count: columns.count))
        if let source, rows.indices.contains(source) {
            for (i, c) in columns.enumerated() where c.flags & 512 == 0 {        // otomatik artan sütun kopyalanmaz
                new.cells[i] = rows[source].cells[i]
                new.touched.insert(i)
            }
        }
        rows.append(new)
        selection = [rows.count - 1]
        revision += 1
        return rows.count - 1
    }

    /// Var olan satırlar silinmek üzere işaretlenir, yeni eklenenler hemen kalkar.
    func delete(_ indexes: IndexSet) {
        finishEditing()
        for i in indexes.reversed() where rows.indices.contains(i) {
            if rows[i].isNew { rows.remove(at: i) } else { rows[i].isDeleted = true }
        }
        selection = []
        revision += 1
    }

    /// Bekleyen bütün değişiklikleri geri alır.
    func revert() {
        finishEditing()
        rows = rows.compactMap { r in r.original.map { SQLRow(cells: $0, original: $0) } }
        selection = []
        revision += 1
    }

    func revert(_ indexes: IndexSet) {
        finishEditing()
        for i in indexes.reversed() where rows.indices.contains(i) {
            if let old = rows[i].original { rows[i] = SQLRow(cells: old, original: old) } else { rows.remove(at: i) }
        }
        selection = []
        revision += 1
    }

    /// Eldeki satırları sıralar; sunucuya gidilmez. Üçüncü tıkta ilk sıraya dönmez, yön değişir.
    func sortLocally(_ column: Int) {
        guard columns.indices.contains(column) else { return }
        let ascending = localSort?.column == column ? !(localSort?.ascending ?? false) : true
        let numeric = columns[column].isNumeric
        func less(_ a: SQLValue, _ b: SQLValue) -> Bool {
            switch (a, b) {
            case (.null, .null): false
            case (.null, _): true
            case (_, .null): false
            case (.text(let x), .text(let y)): numeric ? (Double(x) ?? 0) < (Double(y) ?? 0) : x.localizedStandardCompare(y) == .orderedAscending
            case (.bytes(let x), .bytes(let y)): x.count < y.count
            default: false
            }
        }
        rows.sort { ascending ? less($0.cells[column], $1.cells[column]) : less($1.cells[column], $0.cells[column]) }
        localSort = (column, ascending)
        selection = []
        revision += 1
    }

    /// Hücrenin tek satırlık görünümü.
    static func display(_ value: SQLValue, limit: Int = 300) -> String {
        switch value {
        case .null: return ""
        case .text(let s):
            guard s.utf8.count > limit || s.contains(where: \.isNewline) else { return s }
            return String(s.prefix(limit)).replacing("\r\n", with: " ⏎ ").replacing("\n", with: " ⏎ ").replacing("\r", with: " ⏎ ") + (s.count > limit ? "…" : "")
        case .bytes(let d):
            if d.isEmpty { return "" }
            if d.count <= 64, let s = SQLValue.readable(d), !s.contains(where: \.isNewline) { return s }
            return "0x" + SQLValue.hex(d, limit: 16) + (d.count > 16 ? "… (\(ByteCountFormatter.string(fromByteCount: Int64(d.count), countStyle: .file)))" : "")
        }
    }

    /// Seçili satırlar, sekmeyle ayrılmış metin olarak (Excel'e yapıştırılabilir).
    func tsv(_ indexes: IndexSet, header: Bool = false) -> String {
        func clean(_ v: SQLValue) -> String {
            switch v {
            case .null: "NULL"
            case .text(let s): s.replacing("\t", with: " ").replacing("\r\n", with: " ").replacing("\n", with: " ")
            case .bytes(let d): "0x" + SQLValue.hex(d)
            }
        }
        var lines = header ? [columns.map(\.name).joined(separator: "\t")] : []
        lines += indexes.filter(rows.indices.contains).map { rows[$0].cells.map(clean).joined(separator: "\t") }
        return lines.joined(separator: "\n")
    }

    func inserts(_ indexes: IndexSet, table: String, backslash: Bool = true) -> String {
        let names = columns.map { SQLText.id($0.name) }.joined(separator: ", ")
        return indexes.filter(rows.indices.contains).map { i in
            let values = zip(rows[i].cells, columns).map { SQLText.literal($0, numeric: $1.isNumeric, backslash: backslash) }.joined(separator: ", ")
            return "INSERT INTO \(table) (\(names)) VALUES (\(values));"
        }.joined(separator: "\n")
    }
}

/// Bekleyen düzenlemeleri SQL ifadelerine çevirir.
nonisolated enum SQLEdit {
    struct Statement: Equatable, Sendable {
        var sql: String
        /// Tam bir satırı etkilemeli; etkilemezse satır bu arada değişmiş demektir.
        var expectsOne = false
    }

    /// Satırı bulan koşul. `keys` boşsa karşılaştırılabilen bütün sütunlar kullanılır.
    static func match(_ row: [SQLValue], columns: [SQLColumn], keys: [Int], backslash: Bool = true) -> String {
        let used = keys.isEmpty ? columns.indices.filter { ![4, 5, SQLColumn.json, SQLColumn.geometry].contains(columns[$0].type) } : keys
        let parts = used.map { "\(SQLText.id(columns[$0].name)) <=> \(SQLText.literal(row[$0], numeric: columns[$0].isNumeric, backslash: backslash))" }
        return parts.joined(separator: " AND ") + (keys.isEmpty ? " LIMIT 1" : "")
    }

    /// Önce silmeler, sonra değişiklikler, en son eklemeler: benzersiz değerler çakışmasın.
    static func statements(table: String, columns: [SQLColumn], keys: [Int], rows: [SQLRow], backslash: Bool = true) -> [Statement] {
        func value(_ r: SQLRow, _ i: Int) -> String { SQLText.literal(r.cells[i], numeric: columns[i].isNumeric, backslash: backslash) }
        var deletes: [Statement] = [], updates: [Statement] = [], inserts: [Statement] = []
        for r in rows {
            if let old = r.original {
                let condition = match(old, columns: columns, keys: keys, backslash: backslash)
                if r.isDeleted { deletes.append(.init(sql: "DELETE FROM \(table) WHERE \(condition)", expectsOne: true)) } else if !r.touched.isEmpty {
                    let sets = r.touched.sorted().map { "\(SQLText.id(columns[$0].name)) = \(value(r, $0))" }.joined(separator: ", ")
                    updates.append(.init(sql: "UPDATE \(table) SET \(sets) WHERE \(condition)", expectsOne: true))
                }
            } else {
                let set = r.touched.sorted()
                inserts.append(.init(sql: "INSERT INTO \(table) (\(set.map { SQLText.id(columns[$0].name) }.joined(separator: ", "))) VALUES (\(set.map { value(r, $0) }.joined(separator: ", ")))"))
            }
        }
        return deletes + updates + inserts
    }

    /// Bir UPDATE ya da DELETE'in bulduğu satır sayısı. Değeri değişmeyen satır "etkilenmiş" sayılmaz ama bulunmuştur.
    static func matched(_ r: SQLResult) -> Int {
        if let m = r.info.firstMatch(of: /Rows matched: (\d+)/), let n = Int(m.1) { return n }
        return Int(r.affected)
    }
}

/// Tablonun bir sütunu (`SHOW FULL COLUMNS`).
nonisolated struct SQLField: Sendable, Equatable, Identifiable {
    var name = "", type = ""
    var isNullable = true
    var key = ""
    var defaultValue: String?
    var extra = "", comment = ""
    var id: String { name }

    /// `enum('a','b')` ve `set(…)` türlerinin seçenekleri.
    var options: [String] {
        guard let m = type.firstMatch(of: /^(?:enum|set)\((.*)\)$/) else { return [] }
        return m.1.matches(of: /'((?:[^']|'')*)'/).map { String($0.1).replacing("''", with: "'") }
    }
}

/// Bir tablonun ya da görünümün sekmesi: veri, süzme, düzenleme ve yapı.
@Observable
final class SQLTablePane: Identifiable {
    enum Mode: String, CaseIterable { case data = "Veri", columns = "Sütunlar", indexes = "İndeksler", relations = "İlişkiler", ddl = "SQL" }
    enum Total: Equatable { case unknown, counting, exact(Int) }

    let id = UUID()
    let database: String, table: String, isView: Bool
    @ObservationIgnored unowned let session: SQLSession
    let grid = SQLGridData()
    /// Yapı bölümlerinin (sütunlar, indeksler, ilişkiler) tablosu.
    let detail = SQLGridData()
    var mode = Mode.data { didSet { if mode != oldValue { showDetail() } } }
    private(set) var fields: [SQLField] = []
    /// Satırı tanıyan sütunlar; birincil anahtar ya da boş olamayan benzersiz indeks.
    private(set) var keys: [String] = []
    private(set) var isLoading = false
    private(set) var isSaving = false
    /// Yükleme hatası; tablo yerine gösterilir.
    private(set) var problem: String?
    /// Değişiklikler uygulanırken çıkan hata.
    var saveProblem: String?
    private(set) var ddl = ""
    private(set) var total = Total.unknown
    private(set) var elapsed: Duration?

    var filters: [SQLFilter] = []
    var matchesAny = false
    var rawWhere = ""
    var showsFilter = false
    /// Son yüklemede kullanılan koşul.
    private(set) var appliedWhere = ""
    private(set) var sort: (column: String, ascending: Bool)?
    private(set) var offset = 0
    var limit = 1000 { didSet { if limit != oldValue { offset = 0; turn() } } }

    @ObservationIgnored private var structure: [Mode: SQLResult] = [:]
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var counter: Task<Void, Never>?

    init(session: SQLSession, database: String, table: String, isView: Bool) {
        self.session = session
        self.database = database
        self.table = table
        self.isView = isView
    }

    /// `veritabanı`.`tablo`
    var name: String { SQLText.id(database, table) }
    var isFiltered: Bool { !appliedWhere.isEmpty }
    var activeFilters: Int { filters.count { $0.sql() != nil } + (rawWhere.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1) }
    var canGoBack: Bool { offset > 0 }
    var canGoForward: Bool { if case .exact(let n) = total { offset + limit < n } else { grid.rows.count { !$0.isNew } >= limit } }

    func open() { Task { await loadAll() } }

    private func loadAll() async {
        isLoading = true
        problem = nil
        do {
            guard let columns = try await session.run("SHOW FULL COLUMNS FROM \(name)").first else { throw SQLError.garbled }
            func cell(_ row: [SQLValue], _ name: String) -> String? { columns.index(name).flatMap { SQLResult.string(row[$0]) } }
            fields = columns.rows.map { r in
                SQLField(name: cell(r, "Field") ?? "", type: cell(r, "Type") ?? "", isNullable: cell(r, "Null")?.uppercased() == "YES", key: cell(r, "Key") ?? "",
                         defaultValue: cell(r, "Default"), extra: cell(r, "Extra") ?? "", comment: cell(r, "Comment") ?? "")
            }
            structure[.columns] = Self.pick(columns, [("Field", "Ad"), ("Type", "Tür"), ("Null", "Boş olabilir"), ("Key", "Anahtar"), ("Default", "Varsayılan"), ("Extra", "Ek"), ("Collation", "Karşılaştırma"), ("Comment", "Açıklama")])
            keys = fields.filter { $0.key == "PRI" }.map(\.name)
            if !isView, let indexes = try await session.run("SHOW INDEX FROM \(name)").first {
                structure[.indexes] = Self.pick(indexes, [("Key_name", "İndeks"), ("Seq_in_index", "Sıra"), ("Column_name", "Sütun"), ("Non_unique", "Yinelenebilir"), ("Index_type", "Tür"), ("Cardinality", "Farklı değer"), ("Index_comment", "Açıklama")])
                if keys.isEmpty { keys = Self.uniqueKey(indexes, fields) }
            }
        } catch {
            problem = error.localizedDescription
            isLoading = false
            return
        }
        if filters.isEmpty, let first = fields.first { filters = [SQLFilter(column: first.name, isOn: false)] }
        showDetail()
        await loadPage()
    }

    /// Adı verilen sütunları seçer ve başlıklarını değiştirir.
    static func pick(_ r: SQLResult, _ names: [(String, String)]) -> SQLResult {
        let found = names.compactMap { pair in r.index(pair.0).map { ($0, pair.1) } }
        var out = SQLResult()
        out.columns = found.map { var c = r.columns[$0.0]; c.name = $0.1; return c }
        out.rows = r.rows.map { row in found.map { row[$0.0] } }
        return out
    }

    /// Bütün sütunları boş olamayan ilk benzersiz indeksin sütunları.
    static func uniqueKey(_ indexes: SQLResult, _ fields: [SQLField]) -> [String] {
        let names = indexes.strings("Key_name"), unique = indexes.strings("Non_unique"), columns = indexes.strings("Column_name")
        var groups: [(name: String, columns: [String])] = []
        for i in names.indices where unique[i] == "0" {
            guard let name = names[i], let column = columns[i] else { continue }
            if let g = groups.firstIndex(where: { $0.name == name }) { groups[g].columns.append(column) } else { groups.append((name, [column])) }
        }
        return groups.first { g in g.columns.allSatisfy { c in fields.first { $0.name == c }?.isNullable == false } }?.columns ?? []
    }

    /// Sayfayı yeniden okur; süzme ve sıralama korunur.
    func reload() {
        guard problem == nil || !fields.isEmpty else { return open() }
        Task { await loadPage() }
    }

    /// Yenile düğmesi: bekleyen değişiklik (yazılmakta olan hücre dahil) varken veri yeniden okunmaz.
    func refresh() {
        guard !isBlocked else { return }
        reload()
    }

    /// `recount`: satır sayısı yeniden sorulsun. Sayfa ve sıra değişince aynı kalır, sorulmaz.
    private func loadPage(recount: Bool = true) async {
        round += 1
        let mine = round
        isLoading = true
        problem = nil
        saveProblem = nil
        let clause = SQLFilter.clause(filters, any: matchesAny, raw: rawWhere, backslash: session.usesBackslash)
        var sql = "SELECT * FROM \(name)\(clause)"
        if let sort { sql += " ORDER BY \(SQLText.id(sort.column)) \(sort.ascending ? "ASC" : "DESC")" }
        sql += " LIMIT \(offset), \(limit)"
        let started = ContinuousClock.now
        do {
            guard let r = try await session.run(sql).first else { throw SQLError.garbled }
            guard mine == round else { return }
            grid.isEditable = !isView
            grid.show(r, offset: offset)
            elapsed = .now - started
            count(clause, fresh: recount || clause != appliedWhere)
            appliedWhere = clause
        } catch {
            guard mine == round else { return }
            problem = error.localizedDescription
        }
        isLoading = false
    }

    private func count(_ clause: String, fresh: Bool) {
        // Sayfa dolmadıysa saymaya gerek yok.
        let shown = grid.rows.count
        if shown < limit, shown > 0 || offset == 0 {
            counter?.cancel()
            total = .exact(offset + shown)
            return
        }
        if !fresh, total != .unknown { return }
        counter?.cancel()
        total = .counting
        let mine = round
        counter = Task {
            let n = try? await session.count("SELECT COUNT(*) FROM \(name)\(clause)")
            guard mine == round, !Task.isCancelled else { return }
            total = n.map(Total.exact) ?? .unknown
        }
    }

    // MARK: Gezinme

    private var isBlocked: Bool {
        grid.finishEditing()
        guard grid.hasChanges else { return false }
        session.notice = "Önce bekleyen değişiklikleri uygula ya da geri al."
        return true
    }

    func applyFilter() {
        guard !isBlocked else { return }
        offset = 0
        reload()
    }

    func clearFilter() {
        guard !isBlocked else { return }
        for i in filters.indices { filters[i].isOn = false }
        rawWhere = ""
        offset = 0
        reload()
    }

    /// Hücreye sağ tıklayıp "buna göre süz".
    func filter(column: String, op: SQLFilter.Op, value: String) {
        guard !isBlocked else { return }
        if filters.count == 1, filters[0].sql() == nil { filters = [] }
        filters.append(SQLFilter(column: column, op: op, value: value))
        showsFilter = true
        offset = 0
        reload()
    }

    /// Aynı satırların başka sayfası ya da sırası.
    private func turn() { Task { await loadPage(recount: false) } }

    /// Başlığa tıklama: artan, azalan, sırasız.
    func sort(by column: String) {
        guard !isBlocked else { return }
        if sort?.column == column { sort = sort?.ascending == true ? (column, false) : nil } else { sort = (column, true) }
        offset = 0
        turn()
    }

    func page(_ step: Int) {
        guard !isBlocked else { return }
        offset = max(0, offset + step * limit)
        turn()
    }

    func lastPage() {
        guard !isBlocked, case .exact(let n) = total, n > 0 else { return }
        offset = (n - 1) / limit * limit
        turn()
    }

    func firstPage() {
        guard !isBlocked else { return }
        offset = 0
        turn()
    }

    // MARK: Düzenleme

    /// Kullanıcının hücreye yazdığı metin. Sayı ve tarih sütununda boş bırakmak NULL demektir.
    func type(_ text: String, row: Int, column: Int) {
        guard grid.columns.indices.contains(column) else { return }
        let c = grid.columns[column]
        let isText = !c.isNumeric && !c.isTemporal && c.type != SQLColumn.json
        let canBeNull = c.flags & 1 == 0
        grid.set(text.isEmpty && !isText && canBeNull ? .null : .text(text), row: row, column: column)
    }

    /// Bekleyen değişikliklerin SQL karşılığı.
    var pendingStatements: [SQLEdit.Statement] {
        grid.finishEditing()
        let columns = grid.columns
        let indexes = keys.compactMap { k in columns.firstIndex { $0.name == k } }
        return SQLEdit.statements(table: name, columns: columns, keys: indexes.count == keys.count ? indexes : [], rows: grid.rows, backslash: session.usesBackslash)
    }

    /// Bekleyen değişiklikleri tek işlemde uygular; biri tutmazsa hiçbiri uygulanmaz.
    func apply() async {
        grid.finishEditing()
        guard grid.hasChanges, !isSaving else { return }
        isSaving = true
        saveProblem = nil
        let list = pendingStatements
        do {
            try await session.transaction(list.map(\.sql)) { i, r in
                if list[i].expectsOne, SQLEdit.matched(r) != 1 {
                    throw SQLError(message: "Değiştirilecek satır bulunamadı; bu arada başka biri değiştirmiş ya da silmiş olabilir. Hiçbir değişiklik uygulanmadı. Tabloyu yenileyip yeniden dene.")
                }
            }
            isSaving = false
            await loadPage()
        } catch {
            isSaving = false
            saveProblem = error.localizedDescription
        }
    }

    func discard() {
        grid.revert()
        saveProblem = nil
    }

    // MARK: Yapı

    private func showDetail() {
        switch mode {
        case .data: break
        case .columns, .indexes: detail.show(structure[mode] ?? SQLResult())
        case .relations:
            detail.show(structure[.relations] ?? SQLResult())
            guard structure[.relations] == nil else { return }
            let q = { SQLText.quote($0, backslash: self.session.usesBackslash) }
            let sql = """
                SELECT k.CONSTRAINT_NAME AS `Ad`, k.COLUMN_NAME AS `Sütun`, CONCAT(k.REFERENCED_TABLE_SCHEMA, '.', k.REFERENCED_TABLE_NAME) AS `Bağlı tablo`,
                       k.REFERENCED_COLUMN_NAME AS `Bağlı sütun`, r.UPDATE_RULE AS `Güncellenince`, r.DELETE_RULE AS `Silinince`
                FROM information_schema.KEY_COLUMN_USAGE k
                LEFT JOIN information_schema.REFERENTIAL_CONSTRAINTS r ON r.CONSTRAINT_SCHEMA = k.CONSTRAINT_SCHEMA AND r.CONSTRAINT_NAME = k.CONSTRAINT_NAME AND r.TABLE_NAME = k.TABLE_NAME
                WHERE k.TABLE_SCHEMA = \(q(database)) AND k.TABLE_NAME = \(q(table)) AND k.REFERENCED_TABLE_NAME IS NOT NULL
                ORDER BY k.CONSTRAINT_NAME, k.ORDINAL_POSITION
                """
            Task {
                guard let r = try? await session.run(sql).first else { return }
                structure[.relations] = r
                if mode == .relations { detail.show(r) }
            }
        case .ddl:
            guard ddl.isEmpty else { return }
            Task {
                do {
                    let r = try await session.run("SHOW CREATE \(isView ? "VIEW" : "TABLE") \(name)").first
                    ddl = (r?.rows.first.flatMap { $0.count > 1 ? SQLResult.string($0[1]) : nil } ?? "") + ";"
                } catch { ddl = "-- " + error.localizedDescription }
            }
        }
    }

    /// Yapı değişmiş olabilir: sütunlar ve tanım yeniden okunur.
    func reloadStructure() {
        structure = [:]
        ddl = ""
        Task { await loadAll() }
    }
}

/// Bir SQL sorgusu sekmesi. Kendi bağlantısını kullanır; `USE`, değişkenler ve işlemler sekmeye özeldir.
@Observable
final class SQLQueryPane: Identifiable {
    /// Bir ifadenin çıktısı: satırlar ya da kısa bir bilgi.
    struct Output: Identifiable {
        let id = UUID()
        var statement: String
        var grid: SQLGridData?
        var message: String
        var isError = false
        var elapsed: Duration = .zero
        var isTruncated = false
    }

    /// Belleği korumak için bir sonuçtan en çok bu kadar satır alınır.
    static let maxRows = 50_000

    let id = UUID()
    @ObservationIgnored unowned let session: SQLSession
    let number: Int
    var text: String
    /// Düzenleyicide seçili metin; doluysa yalnızca o çalışır.
    @ObservationIgnored var selectedText = ""
    /// İmlecin metindeki yeri (UTF-8 bayt); "imleçteki ifadeyi çalıştır" için.
    @ObservationIgnored var cursor = 0
    var database: String { didSet { if database != oldValue { useDatabase() } } }
    private(set) var name = ""
    private(set) var savedID: SQLQuery.ID?
    private(set) var savedText = ""
    private(set) var isRunning = false
    private(set) var outputs: [Output] = []
    var shown: Output.ID?
    private(set) var started: ContinuousClock.Instant?

    @ObservationIgnored private var connection: MySQLConnection?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var syncsDatabase = false

    init(session: SQLSession, number: Int, database: String, text: String = "") {
        self.session = session
        self.number = number
        self.database = database
        self.text = text
    }

    var title: String { name.isEmpty ? "Sorgu \(number)" : name }
    var isDirty: Bool { savedID == nil ? !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : text != savedText }
    /// Satır döndüren çıktılar.
    var results: [Output] { outputs.filter { $0.grid != nil } }

    func load(_ q: SQLQuery) {
        savedID = q.id
        name = q.name
        text = q.text
        savedText = q.text
    }

    /// Kaydeder; adı yoksa `name` verilmeli.
    func save(as newName: String? = nil) throws {
        let title = (newName ?? name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let q = SQLQuery(id: savedID ?? UUID(), server: session.server.id, name: title, database: database, text: text)
        try session.store.save(q)
        savedID = q.id
        name = title
        savedText = text
    }

    /// Kayıtlı sorgu listeden silindi: sekme açık kalır, kaydı yokmuş gibi davranır.
    func forget() {
        savedID = nil
        name = ""
        savedText = ""
    }

    private func useDatabase() {
        guard !syncsDatabase, !database.isEmpty, let c = connection else { return }
        Task { _ = try? await c.query("USE \(SQLText.id(database))") }
    }

    private func open() async throws -> MySQLConnection {
        if let c = connection, await c.isAlive() { return c }
        let c = try await session.connect(database: database)
        connection = c
        return c
    }

    enum Scope { case all, current }

    /// Seçim varsa onu, yoksa bütün metni (ya da imleçteki ifadeyi) çalıştırır.
    func run(_ scope: Scope = .all) {
        guard !isRunning else { return }
        var statements = SQLSplitter.split(selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? text : selectedText)
        if scope == .current, selectedText.isEmpty {
            statements = statements.last { $0.range.lowerBound <= cursor }.map { [$0] } ?? Array(statements.prefix(1))
        }
        guard !statements.isEmpty else { return }
        isRunning = true
        isStopping = false
        outputs = []
        shown = nil
        started = .now
        task = Task {
            defer {
                isRunning = false
                started = nil
            }
            let c: MySQLConnection
            do { c = try await open() } catch {
                outputs = [Output(statement: "", message: error.localizedDescription, isError: true)]
                return
            }
            var changed = false
            for s in statements {
                let sql = s.text, began = ContinuousClock.now
                do {
                    let list = try await c.query(bytes: s.bytes, maxRows: Self.maxRows)
                    let took = ContinuousClock.now - began
                    for (i, r) in list.enumerated() {
                        if r.hasRows {
                            let grid = SQLGridData()
                            grid.show(r)
                            outputs.append(Output(statement: sql, grid: grid, message: "\(SQLText.count(r.rows.count)) satır", elapsed: took, isTruncated: r.isTruncated))
                            if shown == nil { shown = outputs.last?.id }
                        } else if i == 0 || r.affected > 0 || !r.info.isEmpty {
                            // Yordamların sonundaki boş onay gösterilmez.
                            var message = "\(SQLText.count(Int(clamping: r.affected))) satır etkilendi"
                            if !r.info.isEmpty { message += " · " + r.info.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ") }
                            if r.warnings > 0 { message += " · \(r.warnings) uyarı" }
                            outputs.append(Output(statement: sql, message: message, elapsed: took))
                        }
                    }
                    if SQLText.changesSchema(sql) { changed = true }
                } catch {
                    let e = error as? SQLError
                    outputs.append(Output(statement: sql, message: e?.isInterrupted == true ? "Sorgu durduruldu." : error.localizedDescription, isError: true, elapsed: .now - began))
                    if e?.isFatal == true { connection = nil }
                    shown = nil      // hata "Mesajlar"da görünür
                    break
                }
                if isStopping { break }
            }
            // USE ile değiştiyse seçili veritabanı da değişsin.
            if let now = try? await c.query("SELECT DATABASE()").first?.first, now != database {
                syncsDatabase = true
                database = now
                syncsDatabase = false
            }
            if changed { session.schemaChanged(in: database) }
        }
    }

    /// Yürüyen ifadeyi durdurur; sıradakiler çalışmaz.
    func stop() {
        guard isRunning else { return }
        isStopping = true
        connection?.cancel()
    }

    func disconnected() {
        let c = connection
        connection = nil
        Task { await c?.close() }
    }

    func closed() {
        stop()
        disconnected()
    }
}
