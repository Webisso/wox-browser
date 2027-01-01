import AppKit
import Foundation
import SwiftUI
import Testing
@testable import WoxBrowser

/// Gerçek bir MySQL sunucusuyla; `WOX_MYSQL=<port>` verilince çalışır. Sunucuda şifresiz `root`,
/// `wox` ("gizli şifre") ve sha256_password ile `eski` ("abc123") kullanıcıları ve `dukkan` veritabanı bulunmalı:
/// hepsini `Tests/sql-test.sql` kurar.
@Suite(.serialized, .timeLimit(.minutes(2)), .enabled(if: ProcessInfo.processInfo.environment["WOX_MYSQL"] != nil)) struct SQLLiveTests {
    static var port: Int { Int(ProcessInfo.processInfo.environment["WOX_MYSQL"] ?? "") ?? 3306 }

    static func target(_ user: String = "wox", _ password: String = "gizli şifre", tls: SQLTarget.TLS = .preferred, database: String = "dukkan") -> SQLTarget {
        SQLTarget(host: "127.0.0.1", port: port, user: user, password: password, database: database, tls: tls)
    }

    @Test func logsInEveryWay() async throws {
        for tls in [SQLTarget.TLS.preferred, .required, .off] {
            for (user, password) in [("root", ""), ("wox", "gizli şifre"), ("eski", "abc123")] {
                // Önbellek boşalınca sunucu şifrenin tamamını ister: TLS'te açık, TLS'siz RSA ile.
                let root = try await MySQLConnection.open(Self.target("root", "", database: ""))
                _ = try await root.query("FLUSH PRIVILEGES")
                await root.close()
                for _ in 0..<2 {
                    let c = try await MySQLConnection.open(Self.target(user, password, tls: tls))
                    #expect(c.isSecure == (tls != .off))
                    #expect(try await c.query("SELECT CURRENT_USER(), DATABASE()").first?.rows == [[.text("\(user)@%"), .text("dukkan")]] || user == "root")
                    await c.close()
                }
            }
        }
        await #expect(throws: SQLError.self) { try await MySQLConnection.open(Self.target("wox", "yanlış")) }
        do { _ = try await MySQLConnection.open(Self.target("wox", "yanlış")) } catch let e as SQLError { #expect(e.isDenied && e.isFatal) }
        // Sertifika kendinden imzalı: denetleyen bağlantı kurulmaz.
        await #expect(throws: SQLError.self) { try await MySQLConnection.open(Self.target(tls: .verified)) }
        do { _ = try await MySQLConnection.open(SQLTarget(host: "127.0.0.1", port: 1, user: "x")) } catch let e as SQLError { #expect(e.message.contains("kabul etmiyor")) }
    }

    @Test func readsEveryKindOfValue() async throws {
        let c = try await MySQLConnection.open(Self.target())
        let r = try #require(try await c.query("SELECT id, ad, eposta, bakiye, aktif, notlar, ayar, foto, kayit, bayrak FROM musteriler WHERE id IN (17, 50, 99) ORDER BY id").first)
        #expect(r.columns.map(\.name) == ["id", "ad", "eposta", "bakiye", "aktif", "notlar", "ayar", "foto", "kayit", "bayrak"])
        #expect(r.columns.map(\.typeName) == ["int unsigned", "varchar", "varchar", "decimal", "tinyint", "text", "json", "blob", "datetime", "bit"])
        #expect(r.columns[0].isPrimaryKey && r.columns[0].table == "musteriler" && r.columns[0].schema == "dukkan" && r.columns[7].isBinary && !r.columns[6].isBinary)
        #expect(r.rows.count == 3 && r.rows[0][0] == .text("17") && r.rows[0][2] == .null && r.rows[0][9] == .text("5"))
        guard case .bytes(let photo) = r.rows[1][7] else { Issue.record("foto"); return }
        #expect(photo.count == 32)
        #expect(r.rows[2][5].string?.contains("\"tırnak\" ve 'tek'") == true)
        #expect(r.rows[2][6].string?.contains("\"puan\": 99") == true)
        // Değişiklikler ve hatalar
        let insert = try #require(try await c.query("INSERT INTO gunluk VALUES (NOW(), 'test satırı', 7), (NOW(), 'test satırı', 8)").first)
        #expect(insert.affected == 2 && !insert.hasRows && insert.info.contains("Records: 2"))
        #expect(try await c.query("DELETE FROM gunluk WHERE mesaj = 'test satırı'").first?.affected == 2)
        do { _ = try await c.query("SELECT * FROM yok_boyle_tablo") } catch let e as SQLError { #expect(e.code == 1146 && !e.isFatal) }
        #expect(try await c.query("SELECT 1 + 1").first?.first == "2")
        // Birden çok sonuç döndüren yordam
        _ = try await c.query("DROP PROCEDURE IF EXISTS iki_sonuc")
        _ = try await c.query("CREATE PROCEDURE iki_sonuc() BEGIN SELECT 1 AS a; SELECT 2 AS b, 3 AS c; END")
        let many = try await c.query("CALL iki_sonuc()")
        #expect(many.count == 3 && many[0].first == "1" && many[1].columns.count == 2 && !many[2].hasRows)
        // 16 MB'ı aşan ifade ve yanıt parçalara bölünür.
        let big = String(repeating: "ş", count: 9_000_000)
        #expect(try await c.query("SELECT LENGTH('\(big)'), '\(big)'").first?.rows.first == [.text("18000000"), .text(big)])
        #expect(await c.isAlive(idle: .zero))
        await c.close()
        #expect(await !c.isAlive())
    }

    @Test func stopsLongQueries() async throws {
        let c = try await MySQLConnection.open(Self.target())
        // Satır sınırı: kalan satırlar beklenmez.
        let start = ContinuousClock.now
        let r = try #require(try await c.query("SELECT a.id, b.id FROM siparisler a JOIN siparisler b", maxRows: 500).first)
        #expect(r.rows.count == 500 && r.isTruncated && ContinuousClock.now - start < .seconds(20))
        #expect(try await c.query("SELECT 5").first?.first == "5")
        // Kullanıcının durdurduğu sorgu
        let slow = Task { try await c.query("SELECT SLEEP(30)") }
        try await Task.sleep(for: .milliseconds(300))
        c.cancel()
        let out = try await slow.value
        #expect(out.first?.first == "1")      // MySQL, kesilen SLEEP için hata yerine 1 döndürür
        #expect(try await c.query("SELECT 6").first?.first == "6")
        // Satır satır okuma
        nonisolated(unsafe) var count = 0, names: [String] = []
        try await c.stream("SELECT id, tutar FROM siparisler", columns: { names = $0.map(\.name) }, row: { _ in count += 1 })
        #expect(count == 20000 && names == ["id", "tutar"])
        struct Stop: Error {}
        count = 0
        await #expect(throws: Stop.self) { try await c.stream("SELECT a.id FROM siparisler a JOIN siparisler b", columns: { _ in }, row: { _ in count += 1; if count == 100 { throw Stop() } }) }
        #expect(count == 100)
        #expect(try await c.query("SELECT 7").first?.first == "7")
        await c.close()
    }
}

/// Sunucu gerektirmeyen parçalar: metin üretme, ifade ayırma, CSV, düzenleme ifadeleri, kayıt.
@Suite struct SQLTextTests {
    @Test func quotesNamesAndValues() {
        #expect(SQLText.id("müşteri`ler") == "`müşteri``ler`")
        #expect(SQLText.id("a", "b") == "`a`.`b`")
        #expect(SQLText.quote("O'Brien\\x\n") == "'O''Brien\\\\x\\n'")
        #expect(SQLText.quote("O'Brien\\x\n", backslash: false) == "'O''Brien\\x\n'")
        #expect(SQLText.literal(.null) == "NULL")
        #expect(SQLText.literal(.text("12.50"), numeric: true) == "12.50")
        #expect(SQLText.literal(.text("1; DROP TABLE x"), numeric: true) == "'1; DROP TABLE x'")      // sayı değilse tırnaksız yazılmaz
        #expect(SQLText.literal(.text("12.50")) == "'12.50'")
        for ok in ["0", "-7", "12.50", ".5", "5.", "1e9", "-1.5E-3", "007"] { #expect(SQLText.isNumber(ok), "\(ok)") }
        for bad in ["", "-", ".", "1e", "1e+", "1.2.3", "12a", " 1", "0x1F", "١٢", "--1", "1 "] { #expect(!SQLText.isNumber(bad), "\(bad)") }
        for ok in ["0", "-7", "12.50", "0.5", "1e9", "-1.5E-3"] { #expect(SQLText.isNumber(ok, json: true), "\(ok)") }
        for bad in ["007", ".5", "5.", "-", "1e", "NaN"] { #expect(!SQLText.isNumber(bad, json: true), "\(bad)") }
        #expect(SQLText.literal(.bytes(Data([0, 255, 16]))) == "0x00FF10" || SQLText.literal(.bytes(Data([0, 255, 16]))) == "0x00ff10")
        #expect(SQLText.literal(.bytes(Data())) == "''")
        #expect(SQLText.verb("  -- açıklama\n/* bir */ (select 1)") == "SELECT")
        #expect(SQLText.reads("show tables") && !SQLText.reads("update t set a = 1") && SQLText.changesSchema("# x\nDrop table t") && !SQLText.changesSchema("INSERT INTO t VALUES (1)"))
        #expect(SQLText.csv("a;b", delimiter: ";") == "\"a;b\"" && SQLText.csv("de\"di") == "\"de\"\"di\"" && SQLText.csv("düz") == "düz" && SQLText.csv("iki\nsatır") == "\"iki\nsatır\"")
        #expect(SQLText.count(1234567) == "1.234.567")
    }

    @Test func buildsFilterClauses() {
        var f = SQLFilter(column: "ad", op: .contains, value: "%50_a")
        #expect(f.sql() == "`ad` LIKE '%\\\\%50\\\\_a%'")
        f.op = .isIn
        f.value = "1, 2,üç"
        #expect(f.sql() == "`ad` IN ('1', '2', 'üç')")
        f.op = .isNull
        #expect(f.sql() == "`ad` IS NULL")
        f.isOn = false
        #expect(f.sql() == nil)
        let a = SQLFilter(column: "sehir", op: .equals, value: "İzmir"), b = SQLFilter(column: "bakiye", op: .greater, value: "100")
        #expect(SQLFilter.clause([a, b, f]) == " WHERE `sehir` = 'İzmir' AND `bakiye` > '100'")
        #expect(SQLFilter.clause([a, b], any: true, raw: " aktif = 1 ") == " WHERE (`sehir` = 'İzmir' OR `bakiye` > '100') AND (aktif = 1)")
        #expect(SQLFilter.clause([f]) == "" && SQLFilter.clause([], raw: "id < 5") == " WHERE (id < 5)")
        #expect(SQLFilter(column: "ad", op: .notEquals, value: "x").sql() == "(`ad` <> 'x' OR `ad` IS NULL)")      // NULL satırlar da "eşit değil" sayılır
    }

    @Test func splitsStatements() {
        let sql = """
            -- baştaki açıklama ; burada
            SELECT 'a;b', "c;d", `e;f` FROM t; # satır sonu ; açıklaması
            INSERT INTO t VALUES ('it''s', 'ters \\' bölü; devam'); /* blok ; açıklama */
            /*!40101 SET NAMES utf8mb4 */;
            DELIMITER ;;
            CREATE PROCEDURE p() BEGIN SELECT 1; SELECT 2; END;;
            DELIMITER ;
            SELECT 3
            """
        let list = SQLSplitter.split(sql).map(\.text)
        #expect(list.count == 5)
        #expect(list[0] == "SELECT 'a;b', \"c;d\", `e;f` FROM t")      // baştaki açıklama ifadeye katılmaz
        #expect(list[1] == "INSERT INTO t VALUES ('it''s', 'ters \\' bölü; devam')")
        #expect(list[2] == "/*!40101 SET NAMES utf8mb4 */")
        #expect(list[3] == "CREATE PROCEDURE p() BEGIN SELECT 1; SELECT 2; END")
        #expect(list[4] == "SELECT 3")
        // Yalnızca açıklama ve boşluk ifade sayılmaz.
        #expect(SQLSplitter.split(" ;; -- yalnız açıklama\n /* bir şey */ ; ").isEmpty)
        // Parça parça beslemek aynı sonucu verir; parça sınırı tırnağın, açıklamanın ve çok baytlı harfin ortasına denk gelebilir.
        let bytes = Array(sql.utf8)
        for size in [1, 2, 3, 7, 64] {
            var s = SQLSplitter(), out: [String] = []
            for start in stride(from: 0, to: bytes.count, by: size) { out += s.feed(bytes[start..<min(start + size, bytes.count)]).map(\.text) }
            out += s.finish().map(\.text)
            #expect(out == list, "parça: \(size)")
        }
        // İmleçteki ifadeyi bulmak için yerler.
        let two = SQLSplitter.split("SELECT 1;\n  SELECT 2;")
        #expect(two.map(\.range) == [0..<8, 12..<20])
    }

    @Test func parsesCSV() {
        var p = CSVParser()
        var rows = p.feed(Array("\u{FEFF}ad,not,yaş\r\n\"Kaya, Ali\",\"iki\nsatır \"\"tırnak\"\"\",30\n,\"\",\n".utf8))
        rows += p.finish()
        #expect(rows == [["ad", "not", "yaş"], ["Kaya, Ali", "iki\nsatır \"tırnak\"", "30"], [nil, "", nil]])      // tırnaksız boş: NULL, tırnaklı boş: boş yazı
        // Son satırda satır sonu olmayabilir; parça sınırı her yere denk gelebilir.
        let text = Array("a;b\n\"x;\"\"y\";2\r\nson;3".utf8)
        for size in [1, 2, 5, 100] {
            var q = CSVParser(delimiter: UInt8(ascii: ";")), out: [[String?]] = []
            for start in stride(from: 0, to: text.count, by: size) { out += q.feed(text[start..<min(start + size, text.count)]) }
            out += q.finish()
            #expect(out == [["a", "b"], ["x;\"y", "2"], ["son", "3"]], "parça: \(size)")
        }
        #expect(CSVParser.detect(Array("a;b;c\n1;2,5;3\n".utf8)) == UInt8(ascii: ";"))
        #expect(CSVParser.detect(Array("a\tb\n1\t2\n".utf8)) == 9)
        #expect(CSVParser.detect(Array("\"a;b;c;d\",x\n1,2\n".utf8)) == UInt8(ascii: ","))      // tırnak içindeki ayırıcı sayılmaz
    }

    @Test func turnsEditsIntoStatements() {
        func column(_ name: String, type: UInt8 = 253, flags: UInt16 = 0) -> SQLColumn { var c = SQLColumn(); c.name = name; c.type = type; c.flags = flags; return c }
        let columns = [column("id", type: 3, flags: 1 | 2 | 512), column("ad"), column("puan", type: 5), column("ayar", type: SQLColumn.json)]
        let grid = SQLGridData()
        var r = SQLResult()
        r.columns = columns
        r.rows = [[.text("1"), .text("Ali"), .text("1.5"), .null], [.text("2"), .text("Veli"), .null, .null], [.text("3"), .text("Can"), .null, .null]]
        grid.show(r)
        #expect(!grid.hasChanges)
        grid.set(.text("Ali'ye"), row: 0, column: 1)
        grid.set(.null, row: 0, column: 2)
        grid.set(.text("Veli"), row: 1, column: 1)      // aynı değer: değişiklik sayılmaz
        grid.delete([2])
        let new = grid.addRow()
        grid.set(.text("Yeni"), row: new, column: 1)
        let copy = grid.addRow(copying: 0)
        #expect(grid.rows[copy].cells[0] == .null && grid.rows[copy].cells[1] == .text("Ali'ye"))      // otomatik artan sütun kopyalanmaz
        grid.delete([copy])
        #expect(grid.rows.count == 4 && grid.changeCount == 4)
        let withKey = SQLEdit.statements(table: "`t`", columns: columns, keys: [0], rows: grid.rows).map(\.sql)
        #expect(withKey == [
            "DELETE FROM `t` WHERE `id` <=> 3",
            "UPDATE `t` SET `ad` = 'Ali''ye', `puan` = NULL WHERE `id` <=> 1",
            "INSERT INTO `t` (`ad`) VALUES ('Yeni')",
        ])
        // Anahtar yoksa satır bütün karşılaştırılabilir değerleriyle bulunur (kayan noktalı ve JSON sütunları hariç), yalnızca biri değişir.
        let noKey = SQLEdit.statements(table: "`t`", columns: columns, keys: [], rows: grid.rows)
        #expect(noKey[0].sql == "DELETE FROM `t` WHERE `id` <=> 3 AND `ad` <=> 'Can' LIMIT 1" && noKey[0].expectsOne)
        #expect(noKey[1].sql == "UPDATE `t` SET `ad` = 'Ali''ye', `puan` = NULL WHERE `id` <=> 1 AND `ad` <=> 'Ali' LIMIT 1")
        #expect(!noKey[2].expectsOne)
        var info = SQLResult()
        info.info = "Rows matched: 1  Changed: 0  Warnings: 0"
        #expect(SQLEdit.matched(info) == 1)      // değeri aynı kalan satır da bulunmuş sayılır
        info.info = ""
        info.affected = 2
        #expect(SQLEdit.matched(info) == 2)
        grid.revert([0])
        #expect(grid.rows[0].cells[1] == .text("Ali") && grid.changeCount == 2)
        grid.revert()
        #expect(!grid.hasChanges && grid.rows.count == 3)
        #expect(grid.tsv([0, 1], header: true) == "id\tad\tpuan\tayar\n1\tAli\t1.5\tNULL\n2\tVeli\tNULL\tNULL")
        #expect(grid.inserts([0], table: "`t`") == "INSERT INTO `t` (`id`, `ad`, `puan`, `ayar`) VALUES (1, 'Ali', 1.5, NULL);")
        grid.sortLocally(1)
        #expect(grid.rows.map(\.cells[1]) == [.text("Ali"), .text("Can"), .text("Veli")])
        grid.sortLocally(1)
        #expect(grid.rows.first?.cells[1] == .text("Veli"))
    }

    @Test func highlightsAndCompletes() {
        let text = "SELECT ad, COUNT(*) FROM `müşteri` WHERE not = 'a''b' -- son\n/* blok */ AND x > 12.5" as NSString
        let tokens = SQLSyntax.tokens(text)
        func kinds(_ s: String) -> [SQLSyntax.Kind] { tokens.filter { text.substring(with: $0.range) == s }.map(\.kind) }
        #expect(kinds("SELECT") == [.keyword] && kinds("COUNT") == [.function] && kinds("'a''b'") == [.string] && kinds("`müşteri`") == [.name])
        #expect(kinds("-- son") == [.comment] && kinds("/* blok */") == [.comment] && kinds("12.5") == [.number])
    }

    @Test func storesServersAndQueries() async throws {
        let file = try Site([:])["sql.json"], key = MemoryKey(), lock = PasswordLock(key: key), store = SQLStore(file: file, lock: lock)
        var s = SQLServer(name: "Canlı", host: "db.ornek.com", user: "kök")
        #expect(SQLServer().problem != nil && s.problem == nil && s.address == "kök@db.ornek.com" && SQLServer(host: "h", port: 3307, user: "u").address == "u@h:3307")
        try await store.save(s, secret: .set("çok gizli"))
        try store.save(SQLQuery(server: s.id, name: "Son siparişler", database: "dukkan", text: "SELECT 1"))
        try store.save(SQLQuery(server: s.id, name: "Aylık ciro", text: "SELECT 2"))
        // Dosyada şifre açık durmaz; yeniden açılınca her şey yerinde.
        #expect(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("çok gizli"))
        let again = SQLStore(file: file, lock: lock)
        s = try #require(again.items.first)
        #expect(try await again.secret(of: s) == "çok gizli")
        #expect(again.queries(of: s.id).map(\.name) == ["Aylık ciro", "Son siparişler"])
        // Adres değişince şifre yeni adrese mühürlenir; "sakla" şifreyi korur.
        s.host = "yeni.ornek.com"
        try await again.save(s, secret: .keep)
        #expect(try await again.secret(of: try #require(again.item(s.id))) == "çok gizli")
        // Yedek: şifreler açık metin olarak ayrı durur, geri yüklenince yeniden mühürlenir.
        let (backup, bad) = try again.backup()
        #expect(bad == 0 && backup.secrets[s.id] == "çok gizli" && backup.servers.first?.secret == nil && backup.queries.count == 2)
        let other = SQLStore(lock: PasswordLock(key: MemoryKey()))
        try other.restore(backup)
        #expect(try await other.secret(of: try #require(other.item(s.id))) == "çok gizli" && other.queries(of: s.id).count == 2)
        try await again.save(s, secret: .remove)
        #expect(again.item(s.id)?.secret == nil)
        // Sunucu silinince sorguları da gider.
        try again.delete(s.id)
        #expect(again.items.isEmpty && again.queries(of: s.id).isEmpty)
    }
}

/// Çalışma alanının tamamı gerçek sunucuda: gezinme, süzme, düzenleme, sorgu, içe ve dışa aktarma.
@Suite(.serialized, .timeLimit(.minutes(3)), .enabled(if: ProcessInfo.processInfo.environment["WOX_MYSQL"] != nil)) struct SQLWorkspaceTests {
    /// Bağlı bir oturum ve yalnızca bu teste ait boş bir veritabanı.
    static func session(_ name: String) async throws -> (SQLSession, SQLStore) {
        let store = SQLStore(lock: PasswordLock(key: MemoryKey()))
        let server = SQLServer(name: "Deneme", host: "127.0.0.1", port: SQLLiveTests.port, user: "root")
        try await store.save(server, secret: .remove)
        let s = SQLSession(server: server, store: store, ssh: SSHStore())
        s.start()
        try await eventually("bağlandı") { s.state == .connected }
        _ = try await s.run("DROP DATABASE IF EXISTS \(SQLText.id(name))")
        #expect(await s.change("CREATE DATABASE \(SQLText.id(name)) CHARACTER SET utf8mb4"))
        try await eventually("veritabanı listede") { s.database(name) != nil }
        return (s, store)
    }

    static func finish(_ s: SQLSession, _ name: String) async throws {
        _ = try await s.run("DROP DATABASE IF EXISTS \(SQLText.id(name))")
        s.end()
        #expect(s.state == .ended(nil))
    }

    static func waitForJob(_ s: SQLSession) async throws -> String {
        try await eventually("aktarım bitti", timeout: .seconds(60)) { s.job?.state != .running }
        defer { s.job = nil }
        switch try #require(s.job).state {
        case .done(let text): return text
        case .failed(let text): Issue.record("Aktarım tutmadı: \(text)"); return ""
        case .running: return ""
        }
    }

    @Test func browsesFiltersSortsAndPages() async throws {
        let (s, _) = try await Self.session("wox_gezinme"); defer { s.end() }
        #expect(s.product.contains("MySQL") && s.isSecure && s.databases.contains { $0.name == "dukkan" } && s.databases.last?.isSystem == true)
        let d = try #require(s.database("dukkan"))
        if !d.isExpanded { s.toggle(d) }
        try await eventually("tablolar") { d.tables?.count == 4 && !d.words.isEmpty }
        #expect(d.tables?.map(\.name) == ["aktif_musteriler", "gunluk", "musteriler", "siparisler"] && d.tables?.first?.isView == true && d.words.contains("musteri_id"))
        s.open(try #require(d.tables?[3]), in: "dukkan")
        let p = try #require(s.activePane?.table)
        try await eventually("ilk sayfa") { p.grid.rows.count == 1000 && p.total == .exact(20000) }
        #expect(p.keys == ["id"] && p.fields.map(\.name) == ["id", "musteri_id", "tutar", "durum", "tarih"] && p.fields[3].options == ["yeni", "hazir", "kargoda", "teslim"])
        #expect(p.canGoForward && !p.canGoBack && p.grid.isEditable)
        // Aynı tablo ikinci kez açılmaz.
        s.open(try #require(d.tables?[3]), in: "dukkan")
        #expect(s.panes.count == 1)
        // Sayfalar
        p.lastPage()
        try await eventually("son sayfa") { p.offset == 19000 && p.grid.rows.first?.cells[0] == .text("19001") }
        #expect(!p.canGoForward && p.canGoBack && p.total == .exact(20000))      // sayfa değişince satırlar yeniden sayılmaz
        p.limit = 100
        try await eventually("sayfa boyu") { p.offset == 0 && p.grid.rows.count == 100 }
        p.page(1)
        try await eventually("ikinci sayfa") { p.grid.rows.first?.cells[0] == .text("101") }
        // Sunucuda sıralama: artan, azalan, sırasız
        p.sort(by: "tutar")
        try await eventually("artan") { p.offset == 0 && p.sort?.ascending == true && p.grid.rows.first?.cells[2] == .text("10.00") }
        p.sort(by: "tutar")
        try await eventually("azalan") { p.sort?.ascending == false && (Double(p.grid.rows.first?.cells[2].string ?? "") ?? 0) > 909 }
        p.sort(by: "tutar")
        try await eventually("sırasız") { p.sort == nil && p.grid.rows.first?.cells[0] == .text("1") }
        // Süzme: koşullar, "biri uysun", elle yazılan koşul
        p.filter(column: "durum", op: .equals, value: "kargoda")
        try await eventually("süzüldü") { p.total == .exact(5000) && p.isFiltered }
        #expect(p.grid.rows.allSatisfy { $0.cells[3] == .text("kargoda") } && p.showsFilter && p.activeFilters == 1)
        p.filters.append(SQLFilter(column: "tutar", op: .greater, value: "900"))
        p.applyFilter()
        try await eventually("iki koşul") { if case .exact(let n) = p.total { n > 0 && n < 200 } else { false } }
        guard case .exact(let both) = p.total else { return }
        p.matchesAny = true
        p.applyFilter()
        try await eventually("biri uysun") { if case .exact(let n) = p.total { n > 5000 } else { false } }
        p.matchesAny = false
        p.rawWhere = "musteri_id = 42"
        p.applyFilter()
        try await eventually("ek koşul") { if case .exact(let n) = p.total { n <= both && p.grid.rows.allSatisfy { $0.cells[1] == .text("42") } } else { false } }
        // Yanlış koşul tabloyu bozmaz; temizleyince geri gelir.
        p.rawWhere = "yok_sutun = 1"
        p.applyFilter()
        try await eventually("hata") { p.problem?.contains("yok_sutun") == true }
        p.clearFilter()
        try await eventually("temiz") { p.problem == nil && p.total == .exact(20000) && !p.isFiltered }
        // Yapı
        p.mode = .columns
        #expect(p.detail.columns.map(\.name).prefix(3) == ["Ad", "Tür", "Boş olabilir"] && p.detail.rows.count == 5)
        p.mode = .indexes
        #expect(p.detail.rows.count == 2)
        p.mode = .relations
        try await eventually("ilişkiler") { p.detail.rows.first?.cells[2] == .text("dukkan.musteriler") }
        p.mode = .ddl
        try await eventually("tanım") { p.ddl.hasPrefix("CREATE TABLE `siparisler`") && p.ddl.contains("fk_musteri") }
        // Görünüm salt okunur
        s.open(try #require(d.tables?[0]), in: "dukkan")
        let v = try #require(s.activePane?.table)
        try await eventually("görünüm") { v.grid.rows.count == 1000 }
        #expect(v.isView && !v.grid.isEditable && s.panes.count == 2)
        s.close(.table(v))
        #expect(s.panes.count == 1 && s.selected == p.id)
        try await Self.finish(s, "wox_gezinme")
    }

    @Test func editsRowsInOneTransaction() async throws {
        let db = "wox_duzenleme", (s, _) = try await Self.session(db); defer { s.end() }
        _ = try await s.run("CREATE TABLE \(db).kisi (id INT AUTO_INCREMENT PRIMARY KEY, ad VARCHAR(90) NOT NULL, eposta VARCHAR(80) UNIQUE, yas INT NULL, notlar TEXT, veri BLOB, durum ENUM('a','b') NOT NULL DEFAULT 'a')")
        _ = try await s.run("INSERT INTO \(db).kisi (ad, eposta, yas) VALUES ('Ali', 'ali@x.com', 30), ('Veli', 'veli@x.com', NULL), ('Can', NULL, 41)")
        _ = try await s.run("CREATE TABLE \(db).anahtarsiz (ad VARCHAR(20), puan INT)")
        _ = try await s.run("INSERT INTO \(db).anahtarsiz VALUES ('x', 1), ('x', 1), ('y', NULL)")
        let d = try #require(s.database(db))
        await s.loadTables(d)
        s.open(SQLTable(name: "kisi", isView: false), in: db)
        let p = try #require(s.activePane?.table)
        try await eventually("okundu") { p.grid.rows.count == 3 && p.keys == ["id"] }
        func read(_ sql: String) async throws -> [[SQLValue]] { try await s.run(sql).first?.rows ?? [] }
        // Değiştir, sil, ekle: hepsi birlikte uygulanır.
        p.type("Ali'nin \"yeni\" adı \\ ters bölü\nikinci satır", row: 0, column: 1)
        p.type("", row: 0, column: 3)          // sayı sütununda boş: NULL
        p.type("", row: 1, column: 4)          // yazı sütununda boş: boş yazı
        p.grid.set(.bytes(Data([0, 1, 2, 255])), row: 1, column: 5)
        p.grid.delete([2])
        let new = p.grid.addRow()
        p.type("Yeni Kişi", row: new, column: 1)
        p.type("b", row: new, column: 6)
        #expect(p.grid.changeCount == 6 && p.pendingStatements.count == 4 && s.hasUnsaved)
        // Bekleyen değişiklik varken sayfa değişmez, süzülmez.
        p.applyFilter()
        #expect(s.notice?.contains("bekleyen") == true)
        await p.apply()
        #expect(p.saveProblem == nil, "\(p.saveProblem ?? "") \(p.pendingStatements.map(\.sql))")
        #expect(!p.grid.hasChanges && !s.hasUnsaved)
        #expect(try await read("SELECT id, ad, yas, notlar, HEX(veri), durum FROM \(db).kisi ORDER BY id") == [
            [.text("1"), .text("Ali'nin \"yeni\" adı \\ ters bölü\nikinci satır"), .null, .null, .null, .text("a")],
            [.text("2"), .text("Veli"), .null, .text(""), .text("000102FF"), .text("a")],
            [.text("4"), .text("Yeni Kişi"), .null, .null, .null, .text("b")],
        ])
        #expect(p.grid.rows.count == 3 && p.grid.rows[2].cells[0] == .text("4"))      // yeniden okundu: verilen kimlik görünüyor
        // Biri tutmazsa hiçbiri uygulanmaz: benzersiz e-posta çakışıyor.
        p.type("Değişti", row: 0, column: 1)
        let bad = p.grid.addRow()
        p.type("Çakışan", row: bad, column: 1)
        p.type("veli@x.com", row: bad, column: 2)
        await p.apply()
        #expect(p.saveProblem?.contains("Duplicate") == true && p.grid.hasChanges)
        #expect(try await read("SELECT ad FROM \(db).kisi WHERE id = 1").first?.first?.string?.hasPrefix("Ali'nin") == true)
        p.discard()
        #expect(!p.grid.hasChanges && p.saveProblem == nil && p.grid.rows.count == 3)
        // Bu arada başkası satırı sildiyse: uygulanmaz, açıklanır.
        p.type("Geç kaldı", row: 1, column: 1)
        _ = try await s.run("DELETE FROM \(db).kisi WHERE id = 2")
        await p.apply()
        #expect(p.saveProblem?.contains("bulunamadı") == true)
        p.discard()
        // Değeri aynı kalan güncelleme "bulunamadı" sayılmaz.
        p.reload()
        try await eventually("yenilendi") { p.grid.rows.count == 2 }
        _ = try await s.run("UPDATE \(db).kisi SET durum = 'b' WHERE id = 1")
        p.type("b", row: 0, column: 6)
        await p.apply()
        #expect(p.saveProblem == nil)
        // Anahtarsız tablo: aynı iki satırdan yalnızca biri değişir.
        s.open(SQLTable(name: "anahtarsiz", isView: false), in: db)
        let k = try #require(s.activePane?.table)
        try await eventually("anahtarsız") { k.grid.rows.count == 3 }
        #expect(k.keys.isEmpty)
        k.type("9", row: 0, column: 1)
        k.grid.delete([2])
        await k.apply()
        #expect(k.saveProblem == nil)
        #expect(try await read("SELECT ad, puan FROM \(db).anahtarsiz ORDER BY puan") == [[.text("x"), .text("1")], [.text("x"), .text("9")]])
        // Tablo işlemleri
        await s.rename(SQLTable(name: "anahtarsiz", isView: false), in: db, to: "yeni ad")
        #expect(d.tables?.map(\.name) == ["kisi", "yeni ad"] && !s.panes.contains { $0.table?.table == "anahtarsiz" })
        await s.truncate(SQLTable(name: "kisi", isView: false), in: db)
        try await eventually("boşaldı") { p.grid.rows.isEmpty }
        await s.drop(SQLTable(name: "kisi", isView: false), in: db)
        #expect(d.tables?.map(\.name) == ["yeni ad"] && s.panes.isEmpty)
        await s.dropDatabase(db)
        #expect(s.database(db) == nil)
        s.end()
    }

    @Test func runsAndSavesQueries() async throws {
        let db = "wox_sorgu", (s, store) = try await Self.session(db); defer { s.end() }
        let q = s.newQuery(database: "dukkan")
        #expect(q.title == "Sorgu 1" && !q.isDirty && s.activePane?.query === q)
        q.text = "SELECT id, ad FROM musteriler WHERE id <= 3;\nUPDATE gunluk SET seviye = seviye WHERE 1 = 0;\nSELECT COUNT(*) AS n FROM siparisler; -- son"
        q.run()
        try await eventually("bitti") { !q.isRunning && q.outputs.count == 3 }
        #expect(q.results.count == 2 && q.shown == q.results[0].id && q.results[0].grid?.rows.count == 3 && q.results[1].grid?.rows.first?.cells == [.text("20000")])
        #expect(q.outputs[1].message.contains("0 satır etkilendi") && q.outputs[1].message.contains("Rows matched: 0") && !q.outputs[1].isError)
        // Seçili metin varsa yalnızca o; imleçteki ifade.
        q.selectedText = "SELECT 41 + 1"
        q.run()
        try await eventually("seçim") { !q.isRunning && q.results.first?.grid?.rows.first?.cells == [.text("42")] }
        q.selectedText = ""
        q.cursor = q.text.utf8.count - 20
        q.run(.current)
        try await eventually("imleçteki") { !q.isRunning && q.outputs.count == 1 && q.results.first?.grid?.columns.first?.name == "n" }
        // Hata: sonraki ifadeler çalışmaz, mesajlar öne gelir.
        q.text = "SELECT 1; SELEC 2; SELECT 3"
        q.run()
        try await eventually("hata") { !q.isRunning && q.outputs.count == 2 }
        #expect(q.outputs[1].isError && q.outputs[1].message.contains("SELEC") && q.shown == nil)
        // USE veritabanı seçimini değiştirir; şema değişince liste tazelenir.
        q.text = "USE \(db); CREATE TABLE t (a INT); INSERT INTO t VALUES (1), (2), (3);"
        q.run()
        try await eventually("use") { !q.isRunning && q.database == db && s.database(db) != nil }
        #expect(q.outputs.last?.message.contains("3 satır etkilendi") == true)
        // Uzun sorgu durdurulur, bağlantı kullanılmaya devam eder.
        q.text = "SELECT SLEEP(30)"
        q.run()
        try await eventually("çalışıyor") { q.isRunning && q.started != nil }
        try await Task.sleep(for: .milliseconds(300))
        q.stop()
        try await eventually("durdu", timeout: .seconds(8)) { !q.isRunning }
        q.text = "SELECT COUNT(*) FROM t"
        q.run()
        try await eventually("sonra") { !q.isRunning && q.results.first?.grid?.rows.first?.cells == [.text("3")] }
        // Kaydetme
        #expect(q.isDirty && s.hasUnsaved)
        try q.save(as: "  Satır sayısı ")
        #expect(!q.isDirty && q.title == "Satır sayısı" && store.queries(of: s.server.id).map(\.text) == ["SELECT COUNT(*) FROM t"])
        q.text += " WHERE a > 1"
        #expect(q.isDirty)
        try q.save()
        #expect(store.queries(of: s.server.id).count == 1 && store.queries(of: s.server.id)[0].database == db)
        // Kayıtlı sorgu yeniden açılınca aynı sekmeye gider; kapatılıp açılınca metni gelir.
        let saved = try #require(store.queries(of: s.server.id).first)
        s.open(saved)
        #expect(s.panes.count == 1)
        s.close(.query(q))
        s.open(saved)
        let again = try #require(s.activePane?.query)
        #expect(again !== q && again.text == "SELECT COUNT(*) FROM t WHERE a > 1" && again.database == db && !again.isDirty)
        try await Self.finish(s, db)
    }

    @Test func exportsAndImports() async throws {
        let db = "wox_aktarim", (s, _) = try await Self.session(db); defer { s.end() }
        let folder = try Site([:]).root
        func read(_ sql: String) async throws -> [[SQLValue]] { try await s.run(sql).first?.rows ?? [] }
        let sum = "SELECT COUNT(*), SUM(CRC32(CONCAT_WS('|', id, ad, IFNULL(eposta, '∅'), IFNULL(sehir, '∅'), bakiye, aktif, IFNULL(notlar, '∅'), IFNULL(ayar, '∅'), IFNULL(HEX(foto), '∅'), kayit, bayrak + 0))) FROM"
        let original = try await read("\(sum) dukkan.musteriler")
        // Veritabanının tamamı SQL dökümü olarak çıkar, başka bir veritabanına yüklenir.
        let dump = folder.appending(path: "dukkan.sql")
        s.startJob("döküm", database: "dukkan", file: dump) { c, report in
            let r = try await SQLTransfer.exportDatabase(c, database: "dukkan", to: dump, options: SQLExportOptions(), report: report)
            return "\(r.tables) \(r.rows)"
        }
        #expect(try await Self.waitForJob(s) == "4 25204")
        let text = try String(contentsOf: dump, encoding: .utf8)
        #expect(text.contains("CREATE TABLE `musteriler`") && text.contains("DROP VIEW IF EXISTS `aktif_musteriler`") && text.contains("DELIMITER ;;") && text.contains("iki_sonuc"))
        s.startJob("yükleme", database: db) { c, report in
            let r = try await SQLTransfer.runFile(c, url: dump, stopsOnError: true, report: report)
            return r.errors.isEmpty ? "tamam" : r.errors.joined(separator: "\n")
        }
        #expect(try await Self.waitForJob(s) == "tamam")
        #expect(try await read("\(sum) \(db).musteriler") == original)
        #expect(try await read("SELECT COUNT(*) FROM \(db).siparisler").first?.first == .text("20000"))
        #expect(try await read("SELECT COUNT(*) FROM \(db).aktif_musteriler").first?.first == (try await read("SELECT COUNT(*) FROM dukkan.aktif_musteriler").first?.first))
        #expect(try await read("CALL \(db).iki_sonuc()").first == [.text("1")])
        // Tek tablo: CSV ve JSON olarak çıkar, boş tabloya geri girer; değerler birebir aynı kalır.
        for format in [SQLExportOptions.Format.csv, .json] {
            let o = SQLExportOptions(format: format, delimiter: ";", excel: true)
            let file = folder.appending(path: "musteriler.\(format.rawValue)")
            s.startJob("dışa", database: "dukkan", file: file) { c, report in
                String(try await SQLTransfer.exportTable(c, database: "dukkan", table: "musteriler", isView: false, clause: "", to: file, options: o, report: report))
            }
            #expect(try await Self.waitForJob(s) == "5200")
            let preview = try await SQLTransfer.preview(file)
            #expect(preview.isJSON == (format == .json) && (format == .json || preview.delimiter == UInt8(ascii: ";")) && Set(preview.first).isSuperset(of: ["id", "ad", "foto"]) && preview.sample.count == 5)
            // İkili sütun (foto) CSV'de onaltılık, JSON'da base64 yazılır; metin olarak geri girmez, bu yüzden eşleştirilmez.
            let fields = ["id", "ad", "eposta", "sehir", "bakiye", "aktif", "notlar", "ayar", "kayit"]
            let plan = SQLImportPlan(url: file, isJSON: preview.isJSON, delimiter: preview.delimiter, hasHeader: true,
                                     mapping: Dictionary(uniqueKeysWithValues: fields.map { ($0, preview.first.firstIndex(of: $0)!) }), emptyIsNull: true, replaces: true)
            let name = SQLText.id(db, "musteriler")
            s.startJob("içe", database: db) { c, report in String(try await SQLTransfer.importRows(c, table: name, plan: plan, report: report)) }
            #expect(try await Self.waitForJob(s) == "5200")
            let check = "SELECT COUNT(*), SUM(CRC32(CONCAT_WS('|', id, ad, IFNULL(eposta, '∅'), IFNULL(sehir, '∅'), bakiye, aktif, IFNULL(notlar, '∅'), IFNULL(ayar, '∅'), kayit))) FROM"
            #expect(try await read("\(check) \(db).musteriler") == (try await read("\(check) dukkan.musteriler")), "\(format)")
        }
        // Süzülmüş satırlar SQL olarak: tablo tanımıyla birlikte.
        let o = SQLExportOptions(format: .sql, drop: true)
        let part = folder.appending(path: "parca.sql")
        s.startJob("parça", database: "dukkan", file: part) { c, report in
            String(try await SQLTransfer.exportTable(c, database: "dukkan", table: "gunluk", isView: false, clause: " WHERE `seviye` = '2'", to: part, options: o, report: report))
        }
        #expect(try await Self.waitForJob(s) == "2")
        _ = try await s.run("DROP TABLE \(db).gunluk")
        s.startJob("parça yükle", database: db) { c, report in String(try await SQLTransfer.runFile(c, url: part, stopsOnError: true, report: report).count) }
        #expect(try await Self.waitForJob(s) == "3")      // DROP, CREATE, INSERT
        #expect(try await read("SELECT mesaj, seviye FROM \(db).gunluk") == [[.text("ikinci"), .text("2")], [.text("ikinci"), .text("2")]])
        // Bellekteki satırlar (sorgu sonucu, seçim)
        let r = try #require(try await s.run("SELECT id, ad, eposta FROM dukkan.musteriler WHERE id IN (16, 17)").first)
        let small = folder.appending(path: "secim.csv")
        #expect(try await SQLTransfer.export(columns: r.columns, rows: r.rows, table: "musteriler", to: small, options: SQLExportOptions()) == 2)
        #expect(try String(contentsOf: small, encoding: .utf8) == "id,ad,eposta\r\n16,Ayşe Demir,kisi16@ornek.com\r\n17,Mehmet Demir,\r\n")
        // Tutmayan içe aktarma tabloya dokunmaz.
        let broken = folder.appending(path: "bozuk.csv")
        try Data("id,ad\n900001,Bir\n900002,İki\n900001,Yine Bir\n".utf8).write(to: broken)
        let before = try await read("SELECT COUNT(*) FROM \(db).musteriler")
        let plan = SQLImportPlan(url: broken, mapping: ["id": 0, "ad": 1])
        let name = SQLText.id(db, "musteriler")
        s.startJob("bozuk", database: db) { c, report in String(try await SQLTransfer.importRows(c, table: name, plan: plan, report: report)) }
        try await eventually("bozuk bitti") { s.job?.state != .running }
        guard case .failed(let message) = s.job?.state else { Issue.record("tutmamalıydı"); return }
        #expect(message.contains("Duplicate") && message.contains("Hiçbir satır eklenmedi"))
        s.job = nil
        #expect(try await read("SELECT COUNT(*) FROM \(db).musteriler") == before)
        // Hatada durmayan SQL dosyası: tutmayanlar atlanır ve sayılır.
        let mixed = folder.appending(path: "karisik.sql")
        try Data("CREATE TABLE z (a INT PRIMARY KEY);\nINSERT INTO z VALUES (1);\nINSERT INTO z VALUES (1);\nINSERT INTO z VALUES (2);\n".utf8).write(to: mixed)
        s.startJob("karışık", database: db) { c, report in
            let r = try await SQLTransfer.runFile(c, url: mixed, stopsOnError: false, report: report)
            return "\(r.count) \(r.errors.count)"
        }
        #expect(try await Self.waitForJob(s) == "3 1")
        try await Self.finish(s, db)
    }

    @Test func connectsThroughSSHTunnelAndAsksForPassword() async throws {
        let d = try await SSHConnectionTests.Daemon(18829), ssh = SSHStore(), store = SQLStore(lock: PasswordLock(key: MemoryKey()))
        let hop = d.server()
        try await ssh.save(hop, secret: .remove)
        var server = SQLServer(name: "Tünelli", host: "127.0.0.1", port: SQLLiveTests.port, user: "wox", database: "dukkan")
        server.tunnel = hop.id
        try await store.save(server, secret: .remove)
        let s = SQLSession(server: server, store: store, ssh: ssh)
        s.tunnelOptions = d.options
        s.start()
        // SSH sunucusunun kimliği ilk bağlantıda sorulur; soru veritabanı sekmesinde görünür.
        try await eventually("kimlik soruldu") { s.tunnel?.question != nil }
        guard case .newHost(let print) = s.tunnel?.question?.kind else { Issue.record("\(String(describing: s.tunnel?.question))"); return }
        #expect(print.hasPrefix("SHA256:"))
        s.tunnel?.answer("yes")
        // Kayıtlı şifre yok: sorulur. Yanlışsa yeniden sorulur.
        try await eventually("şifre soruldu") { s.state == .password(retry: false) }
        #expect(s.tunnel == nil)
        s.start(password: "yanlış")
        try await eventually("yeniden soruldu") { s.state == .password(retry: true) }
        s.start(password: "gizli şifre", remember: true)
        try await eventually("bağlandı") { s.state == .connected }
        #expect(s.tunnel != nil && s.isSecure && s.database("dukkan")?.isExpanded == true)
        #expect(try await store.secret(of: try #require(store.item(server.id))) == "gizli şifre")
        #expect(try await s.run("SELECT CURRENT_USER(), COUNT(*) FROM dukkan.gunluk").first?.rows == [[.text("wox@%"), .text("4")]])
        // Sorgu sekmeleri ve aktarımlar da tünelden geçer.
        let q = s.newQuery(database: "dukkan")
        q.text = "SELECT DATABASE()"
        q.run()
        try await eventually("sorgu") { !q.isRunning && q.results.first?.grid?.rows.first?.cells == [.text("dukkan")] }
        s.end()
        #expect(s.state == .ended(nil) && s.tunnel == nil)
        // Kayıtlı şifreyle, soru sormadan yeniden bağlanır.
        s.restart()
        try await eventually("yeniden bağlandı") { s.state == .connected }
        #expect(s.panes.count == 1)      // açık sekmeler yerinde
        s.end()
        // SSH sunucusu silinmişse açıklanır.
        try ssh.delete(hop.id)
        s.restart()
        try await eventually("açıklama") { if case .ended(let m?) = s.state { m.contains("SSH sunucusu silinmiş") } else { false } }
        // Veritabanı sunucusuna ulaşılamıyorsa tünel kapanır.
        try await ssh.save(hop, secret: .remove)
        var closed = server
        closed.port = 1
        try await store.save(closed, secret: .keep)
        s.restart()
        try await eventually("ulaşılamadı", timeout: .seconds(20)) { if case .ended(let m?) = s.state { m.contains("ulaşılamıyor") } else { false } }
        #expect(s.tunnel == nil)
    }

    @Test func opensInTabs() async throws {
        let store = SQLStore(lock: PasswordLock(key: MemoryKey()))
        let one = SQLServer(name: "Bir", host: "127.0.0.1", port: SQLLiveTests.port, user: "root"), two = SQLServer(name: "İki", host: "127.0.0.1", port: SQLLiveTests.port, user: "root")
        try await store.save(one, secret: .remove)
        try await store.save(two, secret: .remove)
        let b = Browser(sql: store)
        b.show(.sql)
        #expect(b.active.internalPage == .sql && b.active.database == nil && b.tabs.count == 1)
        // Liste sekmesi bağlantıya dönüşür; adresi sunucuyu gösterir.
        b.connect(to: one)
        let first = b.active
        #expect(b.tabs.count == 1 && InternalPage.sqlID(first.url) == one.id && first.displayTitle == "Bir")
        try await eventually("bağlandı") { first.database?.state == .connected }
        #expect(b.isConnected(one) && !b.isConnected(two) && b.liveDatabases == 1)
        // Liste yeniden istenince bağlantı sekmesi liste sayılmaz.
        b.show(.sql)
        #expect(b.tabs.count == 2 && b.active !== first && InternalPage.sqlID(b.active.url) == nil)
        // Aynı sunucu yeniden istenince açık sekmesine geçilir; "yeni sekmede" ayrı oturum açar.
        b.connect(to: one)
        #expect(b.active === first && b.tabs.count == 2)
        b.connect(to: one, another: true)
        #expect(b.tabs.count == 3 && b.active !== first && b.active.database !== first.database)
        b.connect(to: two)
        try await eventually("ikisi de bağlı") { b.liveDatabases == 3 }
        // Kaydedilmemiş iş: sorgu metni.
        #expect(b.unsavedDatabases == 0)
        first.database?.newQuery().text = "SELECT 1"
        #expect(b.unsavedDatabases == 1)
        // Yenile: bağlıyken listeyi tazeler, bağlantı kopmuşsa yeniden bağlanır.
        first.database?.end()
        first.reload()
        try await eventually("yeniden bağlandı") { first.database?.state == .connected }
        #expect(first.database?.panes.count == 1)
        // Sekme başka adrese giderse ya da kapanırsa bağlantı biter.
        let session = try #require(first.database)
        first.load(URL(string: "about:blank")!)
        #expect(first.database == nil && session.state == .ended(nil))
        let last = try #require(b.active.database)
        b.close(b.active)
        #expect(last.state == .ended(nil))
        // Silinmiş sunucunun adresi: bağlantı açılmaz.
        b.newTab(url: InternalPage.sqlURL(UUID()))
        #expect(b.active.openDatabase() == nil)
        b.shutDown(saving: false)
        #expect(b.liveDatabases == 0)
    }
}

/// Tablo ve düzenleyici, ekrana çıkmayan bir pencerede gerçek tuş ve düzenleme yollarıyla.
@Suite(.serialized) struct SQLViewTests {
    private func host(_ view: some View, _ w: CGFloat = 700, _ h: CGFloat = 300) async throws -> NSWindow {
        let host = NSHostingView(rootView: view.frame(width: w, height: h))
        host.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let win = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        return win
    }

    /// Görünüm kurulana kadar bekler; yük altında ilk çizim gecikebilir.
    private func wait<T: NSView>(for type: T.Type, in view: NSView?) async throws -> T {
        try await eventually("\(type) kuruldu") { find(type, in: view) != nil }
        return try #require(find(type, in: view))
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let found = view as? T { return found }
        for child in view.subviews { if let found = find(type, in: child) { return found } }
        return nil
    }

    private func grid() -> SQLGridData {
        func column(_ name: String, type: UInt8 = 253, flags: UInt16 = 0) -> SQLColumn { var c = SQLColumn(); c.name = name; c.type = type; c.flags = flags; return c }
        var r = SQLResult()
        r.columns = [column("id", type: 3, flags: 1 | 2 | 512), column("ad"), column("notlar", type: 252), column("foto", type: 252, flags: 128)]
        r.rows = [[.text("1"), .text("Ali"), .null, .null], [.text("2"), .text("Veli"), .text("tek satır"), .bytes(Data([1, 2, 3]))], [.text("3"), .text("Can"), .text("iki\nsatır"), .null]]
        let data = SQLGridData()
        data.show(r)
        data.isEditable = true
        return data
    }

    @Test func gridEditsCellsInPlace() async throws {
        let data = grid()
        nonisolated(unsafe) var typed: [String] = [], opened: [String] = []
        nonisolated(unsafe) var saves = 0
        let win = try await host(SQLGrid(data, onType: { typed.append("\($1),\($2)=\($0)"); data.set(.text($0), row: $1, column: $2) }, onOpen: { opened.append("\($0),\($1)") },
                                         onSave: { saves += 1 }))
        defer { win.close() }
        let table = try await wait(for: SQLGrid.Table.self, in: win.contentView), c = try #require(table.coordinator)
        try await eventually("satırlar") { table.numberOfRows == 3 && table.numberOfColumns == 5 }      // satır numarası + 4 sütun
        func editor() throws -> NSTextView { try #require(win.firstResponder as? NSTextView) }
        // Enter: yazılan değer bildirilir, tablo yeniden odaklanır.
        c.edit(row: 1, column: 1)
        #expect(try editor().string == "Veli")
        try editor().selectAll(nil)
        try editor().insertText("Yeni Ad", replacementRange: try editor().selectedRange())
        try editor().doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(typed == ["1,1=Yeni Ad"] && data.rows[1].cells[1] == .text("Yeni Ad") && data.rows[1].touched == [1])
        try await eventually("tablo odakta") { win.firstResponder === table }
        // Tab: değer yazılır, yandaki hücre düzenlemeye açılır.
        c.edit(row: 0, column: 1)
        try editor().selectAll(nil)
        try editor().insertText("Ayşe", replacementRange: try editor().selectedRange())
        try editor().doCommand(by: #selector(NSResponder.insertTab(_:)))
        try await eventually("yandaki hücre") { (win.firstResponder as? NSTextView)?.string == "" && typed.count == 2 }
        #expect(typed.last == "0,1=Ayşe")
        // Önceki hücrenin değişikliği tabloya ulaşınca açık düzenleme kapanmaz.
        try await Task.sleep(for: .milliseconds(300))
        #expect(win.firstResponder is NSTextView)
        // NULL hücre değiştirilmeden bırakılırsa değişiklik sayılmaz. Esc: vazgeçilir.
        try editor().insertText("yarım", replacementRange: try editor().selectedRange())
        try editor().doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(typed.count == 2 && data.rows[0].cells[2] == .null && win.firstResponder === table)
        c.edit(row: 0, column: 2)
        try editor().doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(typed.count == 2 && data.rows[0].touched == [1])
        // Düğmeler odağı almaz: satır eklemek ya da uygulamak, yazılmakta olan hücreyi önce işler. ⌘S de öyle.
        c.edit(row: 2, column: 1)
        try editor().selectAll(nil)
        try editor().insertText("Yarıda", replacementRange: try editor().selectedRange())
        let new = data.addRow()
        #expect(typed.last == "2,1=Yarıda" && data.rows[2].cells[1] == .text("Yarıda") && data.rows.count == 4 && win.firstResponder === table)
        data.delete([new])
        c.edit(row: 2, column: 1)
        try editor().selectAll(nil)
        try editor().insertText("Can", replacementRange: try editor().selectedRange())
        let save = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                                 characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        #expect(table.performKeyEquivalent(with: save) && saves == 1 && typed.last == "2,1=Can" && data.rows[2].touched.isEmpty)
        try await eventually("tablo yenilendi") { table.numberOfRows == 3 }
        // Çok satırlı ve ikili değerler ayrı pencerede açılır.
        c.edit(row: 2, column: 2)
        c.edit(row: 1, column: 3)
        #expect(opened == ["2,2", "1,3"] && typed.count == 4)
        // Enter ve Sil tuşları: odaktaki hücre düzenlenir, seçili satırlar silinmek üzere işaretlenir.
        c.focus(row: 2, column: 1)
        table.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                                          characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        #expect(try editor().string == "Can")
        try editor().doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        table.selectRowIndexes([1, 2], byExtendingSelection: false)
        table.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                                          characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51)))
        #expect(data.rows.map(\.isDeleted) == [false, true, true])
        // Silinecek satır düzenlenmez; salt okunur tabloda hiçbir hücre düzenlenmez.
        c.edit(row: 1, column: 1)
        #expect(opened.count == 3 && win.firstResponder === table)
        data.revert()
        data.isEditable = false
        c.edit(row: 0, column: 1)
        #expect(opened.count == 4 && !(win.firstResponder is NSTextView))
        // ⌘C seçili satırları sekmeyle ayırarak kopyalar (gerçek panoya testte dokunulmaz).
        table.selectRowIndexes([0], byExtendingSelection: false)
        #expect(data.tsv(table.selectedRowIndexes) == "1\tAli\tNULL\tNULL" && table.validateUserInterfaceItem(NSMenuItem(title: "", action: #selector(SQLGrid.Table.copy(_:)), keyEquivalent: "")))
    }

    @Test func gridSortsAndFollowsData() async throws {
        let data = grid()
        nonisolated(unsafe) var sorted: [String] = []
        let win = try await host(SQLGrid(data, sort: ("ad", false), onSort: { sorted.append($0) }))
        defer { win.close() }
        let table = try await wait(for: SQLGrid.Table.self, in: win.contentView), c = try #require(table.coordinator)
        try await eventually("sütunlar") { table.numberOfColumns == 5 && table.numberOfRows == 3 }
        #expect(table.tableColumns.map(\.title) == ["", "id", "ad", "notlar", "foto"])
        c.tableView(table, didClick: table.tableColumns[2])
        #expect(sorted == ["ad"] && table.indicatorImage(in: table.tableColumns[2]) != nil && table.indicatorImage(in: table.tableColumns[1]) == nil)
        // İlk satır başlığın altında kalmaz.
        let scroll = try #require(table.enclosingScrollView)
        #expect(table.rect(ofRow: 0).minY >= scroll.contentView.bounds.minY + scroll.contentView.contentInsets.top - 0.5)
        // Yeni satır eklenince seçilir ve görünür olur; veri değişince tablo izler.
        let new = data.addRow()
        try await eventually("yeni satır") { table.numberOfRows == 4 && table.selectedRowIndexes == [new] }
        data.delete([new])
        try await eventually("kalktı") { table.numberOfRows == 3 }
    }

    @Test func editorRunsSavesAndCompletes() async throws {
        final class Model: @unchecked Sendable { var text = "SELECT 1;\nSELECT 2;", runs: [SQLQueryPane.Scope] = [], saves = 0, selection = "", cursor = -1 }
        let m = Model()
        let win = try await host(SQLEditor(text: Binding(get: { m.text }, set: { m.text = $0 }), words: ["musteriler", "musteri_id", "siparisler"],
                                           onSelect: { m.selection = $0; m.cursor = $1 }, onRun: { m.runs.append($0) }, onSave: { m.saves += 1 }))
        defer { win.close() }
        let view = try await wait(for: SQLEditor.TextView.self, in: win.contentView)
        #expect(view.string == m.text)
        win.makeFirstResponder(view)
        // Yazılan metin modele gider; seçim ve imleç (UTF-8 bayt) bildirilir.
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.insertText("\nSELECT 'ş' FROM mus", replacementRange: view.selectedRange())
        #expect(m.text.hasSuffix("FROM mus") && m.cursor == m.text.utf8.count && m.selection.isEmpty)
        view.setSelectedRange(NSRange(location: 0, length: 8))
        #expect(m.selection == "SELECT 1" && m.cursor == 0)
        // Renkler: anahtar sözcük mavi, yazı kırmızı.
        let storage = try #require(view.textStorage)
        #expect(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemBlue)
        #expect(storage.attribute(.foregroundColor, at: (m.text as NSString).range(of: "'ş'").location, effectiveRange: nil) as? NSColor == .systemRed)
        // Tamamlama: önce tablo ve sütun adları, sonra SQL sözcükleri.
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        var index = 0
        #expect(view.completions(forPartialWordRange: view.rangeForUserCompletion, indexOfSelectedItem: &index) == ["musteriler", "musteri_id"])
        view.insertText("\nSEL", replacementRange: view.selectedRange())
        #expect(view.completions(forPartialWordRange: view.rangeForUserCompletion, indexOfSelectedItem: &index) == ["SELECT"])
        // ⌘↩ çalıştırır, ⇧⌘↩ imleçtekini çalıştırır, ⌘S kaydeder.
        func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
            return try #require(event)
        }
        let run = try key(36, "\r", .command), runCurrent = try key(36, "\r", [.command, .shift]), save = try key(1, "s", .command)
        #expect(view.performKeyEquivalent(with: run) && view.performKeyEquivalent(with: runCurrent))
        #expect(m.runs == [.all, .current])
        #expect(view.performKeyEquivalent(with: save) && m.saves == 1)
        // Dışarıdan değişen metin (kayıtlı sorgu yüklendi) düzenleyiciye yansır.
        m.text = "SHOW TABLES"
        let pane = NSHostingView(rootView: SQLEditor(text: .constant("SHOW TABLES"), isEditable: false).frame(width: 300, height: 100))
        win.contentView = pane
        pane.layoutSubtreeIfNeeded()
        let readOnly = try await wait(for: SQLEditor.TextView.self, in: pane)
        try await eventually("salt okunur") { readOnly.string == "SHOW TABLES" && !readOnly.isEditable }
    }
}
