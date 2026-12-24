import Foundation
import Observation
import SQLite3

/// Bir profilin gezinme geçmişi. macOS ile gelen SQLite'ta durur; dosya verilmezse yalnızca bellektedir.
@Observable
final class HistoryStore {
    struct Visit: Identifiable, Equatable {
        let id: Int64
        let url: URL
        let title: String
        let date: Date
    }

    /// Her değişiklikte artar; açık listeler kendini yeniler.
    private(set) var revision = 0
    @ObservationIgnored private nonisolated(unsafe) var db: OpaquePointer?

    init(file: URL? = nil) {
        if let file {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        if sqlite3_open(file?.path ?? ":memory:", &db) != SQLITE_OK { NSLog("Geçmiş açılamadı") }
        run("PRAGMA journal_mode=WAL")
        run("PRAGMA secure_delete=ON")     // silinen kayıt dosyada iz bırakmasın
        // `search`: Türkçe harf ve büyük/küçük farkı kaldırılmış başlık + adres.
        run("CREATE TABLE IF NOT EXISTS visits (id INTEGER PRIMARY KEY, url TEXT NOT NULL, title TEXT NOT NULL, search TEXT NOT NULL, date REAL NOT NULL)")
        run("CREATE INDEX IF NOT EXISTS visits_date ON visits(date)")
        run("CREATE INDEX IF NOT EXISTS visits_url ON visits(url)")
    }

    deinit { sqlite3_close_v2(db) }

    func add(_ url: URL, title: String, date: Date = .now) {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        // Aynı sayfa art arda (yenileme) tek kayıt olur.
        if let last = visits(limit: 1).first, last.url == url {
            run("UPDATE visits SET date=?, title=?, search=? WHERE id=?", date.timeIntervalSince1970,
                title.isEmpty ? last.title : title, Self.fold(title.isEmpty ? last.title : title, url), last.id)
        } else {
            run("INSERT INTO visits (url, title, search, date) VALUES (?,?,?,?)",
                url.absoluteString, title, Self.fold(title, url), date.timeIntervalSince1970)
        }
        revision += 1
    }

    /// Başlık çoğu zaman sayfadan sonra gelir.
    func updateTitle(_ url: URL, _ title: String) {
        guard !title.isEmpty else { return }
        run("UPDATE visits SET title=?, search=? WHERE id=(SELECT id FROM visits WHERE url=? ORDER BY date DESC LIMIT 1)",
            title, Self.fold(title, url), url.absoluteString)
        revision += 1
    }

    /// En yeniden eskiye. Yazılan her kelime başlıkta veya adreste geçmelidir.
    func visits(matching query: String = "", limit: Int = 300) -> [Visit] {
        let (condition, words) = Self.condition(query)
        return select("SELECT id, url, title, date FROM visits \(condition) ORDER BY date DESC LIMIT ?", words + [limit])
    }

    /// Her adres bir kez; en çok ve en son girilenler önde.
    func suggestions(_ query: String, limit: Int = 6) -> [Visit] {
        let (condition, words) = Self.condition(query)
        return select("SELECT max(id), url, title, max(date) FROM visits \(condition) GROUP BY url ORDER BY count(*) DESC, max(date) DESC LIMIT ?",
                      words + [limit])
    }

    func delete(_ ids: some Sequence<Int64>) {
        for id in ids { run("DELETE FROM visits WHERE id=?", id) }
        revision += 1
    }

    func clear(since: Date = .distantPast) {
        run("DELETE FROM visits WHERE date>=?", since.timeIntervalSince1970)
        run("PRAGMA wal_checkpoint(TRUNCATE)")
        revision += 1
    }

    func removeOlder(than date: Date) { run("DELETE FROM visits WHERE date<?", date.timeIntervalSince1970) }

    // MARK: SQLite

    private static func fold(_ title: String, _ url: URL) -> String {
        PaletteSearch.fold(title + " " + (url.absoluteString.removingPercentEncoding ?? url.absoluteString))
    }

    private static func condition(_ query: String) -> (String, [Any]) {
        let words = PaletteSearch.fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return ("", []) }
        // instr: "%" ve "_" gibi işaretler özel anlam taşımaz.
        return ("WHERE " + words.map { _ in "instr(search, ?) > 0" }.joined(separator: " AND "), words)
    }

    private func prepare(_ sql: String, _ values: [Any]) -> OpaquePointer? {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else {
            NSLog("Geçmiş hatası: \(String(cString: sqlite3_errmsg(db)))")
            return nil
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, v) in values.enumerated() {
            let n = Int32(i + 1)
            switch v {
            case let v as String: sqlite3_bind_text(s, n, v, -1, transient)
            case let v as Double: sqlite3_bind_double(s, n, v)
            case let v as Int64: sqlite3_bind_int64(s, n, v)
            case let v as Int: sqlite3_bind_int64(s, n, Int64(v))
            default: assertionFailure("Desteklenmeyen tür")
            }
        }
        return s
    }

    private func run(_ sql: String, _ values: Any...) {
        guard let s = prepare(sql, values) else { return }
        while sqlite3_step(s) == SQLITE_ROW {}
        sqlite3_finalize(s)
    }

    private func select(_ sql: String, _ values: [Any]) -> [Visit] {
        guard let s = prepare(sql, values) else { return [] }
        defer { sqlite3_finalize(s) }
        var out: [Visit] = []
        while sqlite3_step(s) == SQLITE_ROW {
            guard let url = URL(string: String(cString: sqlite3_column_text(s, 1))) else { continue }
            out.append(Visit(id: sqlite3_column_int64(s, 0), url: url, title: String(cString: sqlite3_column_text(s, 2)),
                             date: Date(timeIntervalSince1970: sqlite3_column_double(s, 3))))
        }
        return out
    }
}
