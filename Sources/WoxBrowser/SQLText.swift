import Foundation

/// SQL metni üretme: adlar, değerler, koşullar.
nonisolated enum SQLText {
    /// Tablo ve sütun adı.
    static func id(_ name: String) -> String { "`" + name.replacing("`", with: "``") + "`" }
    static func id(_ database: String, _ table: String) -> String { id(database) + "." + id(table) }

    /// Tırnak içinde yazı. `backslash` kapalıysa sunucu ters bölüyü kaçış saymıyor demektir (NO_BACKSLASH_ESCAPES).
    static func quote(_ text: String, backslash: Bool = true) -> String {
        var out = "'"
        out.reserveCapacity(text.utf8.count + 2)
        for c in text.unicodeScalars {
            switch c {
            case "'": out += "''"
            case "\\" where backslash: out += "\\\\"
            case "\0" where backslash: out += "\\0"
            case "\n" where backslash: out += "\\n"
            case "\r" where backslash: out += "\\r"
            case "\u{1A}" where backslash: out += "\\Z"
            default: out.unicodeScalars.append(c)
            }
        }
        return out + "'"
    }

    /// "12", "-3.50", ".5", "1e9" gibi yazılışlar. `json`: JSON'un kabul ettiği dar biçim ("01" ve "5." olmaz).
    /// Dışa aktarmada her hücre için çağrıldığından düzenli ifade kullanılmaz.
    static func isNumber(_ s: String, json: Bool = false) -> Bool {
        let u = Array(s.utf8), n = u.count
        var i = 0
        func digits() -> Int {
            let from = i
            while i < n, u[i] >= 48, u[i] <= 57 { i += 1 }
            return i - from
        }
        if i < n, u[i] == UInt8(ascii: "-") { i += 1 }
        let start = i, whole = digits()
        var fraction = 0, hasDot = false
        if i < n, u[i] == UInt8(ascii: ".") {
            hasDot = true
            i += 1
            fraction = digits()
        }
        if json { guard whole > 0, whole == 1 || u[start] != UInt8(ascii: "0"), !hasDot || fraction > 0 else { return false } } else { guard whole > 0 || fraction > 0 else { return false } }
        if i < n, u[i] | 32 == UInt8(ascii: "e") {
            i += 1
            if i < n, u[i] == UInt8(ascii: "+") || u[i] == UInt8(ascii: "-") { i += 1 }
            guard digits() > 0 else { return false }
        }
        return i == n
    }

    /// Değerin SQL'de yazılışı. `numeric`: sayı sütunlarında tırnaksız yazılır.
    static func literal(_ value: SQLValue, numeric: Bool = false, backslash: Bool = true) -> String {
        switch value {
        case .null: "NULL"
        case .text(let s): numeric && isNumber(s) ? s : quote(s, backslash: backslash)
        case .bytes(let d): d.isEmpty ? "''" : "0x" + SQLValue.hex(d)
        }
    }

    /// LIKE kalıbında özel anlamı olan harfleri yazı hâline getirir.
    static func like(_ text: String) -> String { text.replacing("\\", with: "\\\\").replacing("%", with: "\\%").replacing("_", with: "\\_") }

    /// İfadenin ilk sözcüğü, büyük harfle ("SELECT", "UPDATE"). Baştaki açıklamalar atlanır.
    static func verb(_ sql: String) -> String {
        var s = Substring(sql)
        while true {
            s = s.drop { $0.isWhitespace || $0 == "(" }
            if s.hasPrefix("--") || s.hasPrefix("#") { s = s.drop { !$0.isNewline } }
            else if s.hasPrefix("/*"), !s.hasPrefix("/*!"), let end = s.range(of: "*/") { s = s[end.upperBound...] }
            else { break }
        }
        return s.prefix { $0.isLetter }.uppercased()
    }

    /// Satır döndüren ifade mi? (Sonuç gelmeden, arayüz için tahmin.)
    static func reads(_ sql: String) -> Bool { ["SELECT", "SHOW", "DESCRIBE", "DESC", "EXPLAIN", "WITH", "TABLE", "VALUES", "CHECK", "ANALYZE", "CALL"].contains(verb(sql)) }
    /// Tablo listesini değiştirebilecek ifade.
    static func changesSchema(_ sql: String) -> Bool { ["CREATE", "DROP", "ALTER", "RENAME", "TRUNCATE"].contains(verb(sql)) }

    static func csv(_ field: String, delimiter: Character = ",") -> String {
        guard field.contains(where: { $0 == delimiter || $0 == "\"" || $0.isNewline }) || field.first == " " || field.last == " " else { return field }
        return "\"" + field.replacing("\"", with: "\"\"") + "\""
    }

    static func json(_ text: String) -> String {
        var out = "\""
        for c in text.unicodeScalars {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where c.value < 32: out += String(format: "\\u%04x", c.value)
            default: out.unicodeScalars.append(c)
            }
        }
        return out + "\""
    }

    static func count(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "tr_TR"))) }
}

/// Tablo görünümündeki bir koşul satırı.
nonisolated struct SQLFilter: Identifiable, Equatable, Sendable {
    enum Op: String, CaseIterable, Sendable {
        case contains, notContains, equals, notEquals, startsWith, endsWith, greater, greaterOrEqual, less, lessOrEqual, isIn, isNull, isNotNull

        var title: String {
            switch self {
            case .contains: "içerir"
            case .notContains: "içermez"
            case .equals: "eşittir"
            case .notEquals: "eşit değil"
            case .startsWith: "ile başlar"
            case .endsWith: "ile biter"
            case .greater: "büyüktür"
            case .greaterOrEqual: "büyük ya da eşit"
            case .less: "küçüktür"
            case .lessOrEqual: "küçük ya da eşit"
            case .isIn: "listede (virgülle)"
            case .isNull: "boş (NULL)"
            case .isNotNull: "boş değil"
            }
        }
        var needsValue: Bool { self != .isNull && self != .isNotNull }
    }

    var id = UUID()
    var column = ""
    var op = Op.contains
    var value = ""
    var isOn = true

    func sql(backslash: Bool = true) -> String? {
        guard isOn, !column.isEmpty else { return nil }
        let c = SQLText.id(column)
        func q(_ s: String) -> String { SQLText.quote(s, backslash: backslash) }
        return switch op {
        case .contains: "\(c) LIKE \(q("%" + SQLText.like(value) + "%"))"
        case .notContains: "(\(c) NOT LIKE \(q("%" + SQLText.like(value) + "%")) OR \(c) IS NULL)"
        case .equals: "\(c) = \(q(value))"
        case .notEquals: "(\(c) <> \(q(value)) OR \(c) IS NULL)"
        case .startsWith: "\(c) LIKE \(q(SQLText.like(value) + "%"))"
        case .endsWith: "\(c) LIKE \(q("%" + SQLText.like(value)))"
        case .greater: "\(c) > \(q(value))"
        case .greaterOrEqual: "\(c) >= \(q(value))"
        case .less: "\(c) < \(q(value))"
        case .lessOrEqual: "\(c) <= \(q(value))"
        case .isIn: "\(c) IN (" + value.split(separator: ",", omittingEmptySubsequences: false).map { q($0.trimmingCharacters(in: .whitespaces)) }.joined(separator: ", ") + ")"
        case .isNull: "\(c) IS NULL"
        case .isNotNull: "\(c) IS NOT NULL"
        }
    }

    /// " WHERE …" ya da boş. `raw`: elle yazılan ek koşul.
    static func clause(_ filters: [SQLFilter], any: Bool = false, raw: String = "", backslash: Bool = true) -> String {
        var parts = filters.compactMap { $0.sql(backslash: backslash) }
        if parts.count > 1, any { parts = ["(" + parts.joined(separator: " OR ") + ")"] }
        let extra = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { parts.append("(" + extra + ")") }
        return parts.isEmpty ? "" : " WHERE " + parts.joined(separator: " AND ")
    }
}

/// SQL metnini ifadelere ayırır: tırnakları, açıklamaları ve `DELIMITER` satırlarını tanır.
/// Parça parça beslenebilir; büyük dosyalar belleğe alınmadan işlenir.
nonisolated struct SQLSplitter {
    struct Statement: Equatable, Sendable {
        var bytes: [UInt8]
        /// Bütün metindeki yeri (UTF-8 bayt olarak).
        var range: Range<Int>
        var text: String { String(decoding: bytes, as: UTF8.self) }
    }

    private enum Mode { case code, quote(UInt8), line, block }

    private var buffer: [UInt8] = []
    private var base = 0, start = 0, scan = 0
    private var mode = Mode.code
    private var delimiter: [UInt8] = [UInt8(ascii: ";")]
    private var hasContent = false
    /// İfadenin ilk anlamlı baytı; baştaki açıklamalar ifadeye katılmaz.
    private var first = 0
    /// Şimdiye dek tüketilen bayt; ilerleme çubuğu için.
    var consumed: Int { base + start }

    init() {}

    static func split(_ sql: String) -> [Statement] {
        var s = SQLSplitter()
        return s.feed(Array(sql.utf8)) + s.finish()
    }

    mutating func feed(_ bytes: some Sequence<UInt8>) -> [Statement] {
        buffer.append(contentsOf: bytes)
        return run(final: false)
    }

    mutating func finish() -> [Statement] { run(final: true) }

    private static func isSpace(_ c: UInt8) -> Bool { c == 32 || (9...13).contains(c) }

    private mutating func mark(_ i: Int) {
        if !hasContent { first = i }
        hasContent = true
    }

    private mutating func emit(until end: Int, into out: inout [Statement]) {
        defer { hasContent = false }
        guard hasContent else { return }
        var a = max(start, first), b = end
        while a < b, Self.isSpace(buffer[a]) { a += 1 }
        while b > a, Self.isSpace(buffer[b - 1]) { b -= 1 }
        if a < b { out.append(Statement(bytes: Array(buffer[a..<b]), range: (base + a)..<(base + b))) }
    }

    private mutating func run(final: Bool) -> [Statement] {
        var out: [Statement] = []
        let n = buffer.count
        var i = scan
        scanning: while i < n {
            let c = buffer[i]
            switch mode {
            case .quote(let q):
                if c == UInt8(ascii: "\\"), q != UInt8(ascii: "`") {
                    if i + 1 >= n, !final { break scanning }
                    i = min(i + 2, n)
                } else if c == q {
                    if i + 1 >= n, !final { break scanning }
                    if i + 1 < n, buffer[i + 1] == q { i += 2 } else { mode = .code; i += 1 }
                } else { i += 1 }
            case .line:
                if c == 10 { mode = .code }
                i += 1
            case .block:
                if c == UInt8(ascii: "*") {
                    if i + 1 >= n, !final { break scanning }
                    if i + 1 < n, buffer[i + 1] == UInt8(ascii: "/") { mode = .code; i += 2; continue }
                }
                i += 1
            case .code:
                if Self.isSpace(c) { i += 1; continue }
                if !hasContent, c | 32 == UInt8(ascii: "d") {
                    // "DELIMITER ;;" satırı sunucuya gitmez; ifadelerin neyle bittiğini değiştirir.
                    let word = Array("delimiter".utf8)
                    if i + word.count + 1 > n, !final { break scanning }
                    if i + word.count < n, zip(buffer[i...], word).allSatisfy({ $0 | 32 == $1 }), buffer[i + word.count] == 32 || buffer[i + word.count] == 9 {
                        guard let end = buffer[i...].firstIndex(where: { $0 == 10 || $0 == 13 }) ?? (final ? n : nil) else { break scanning }
                        let new = buffer[(i + word.count)..<end].filter { !Self.isSpace($0) }
                        if !new.isEmpty { delimiter = Array(new) }
                        i = end
                        start = end
                        continue
                    }
                }
                if c == delimiter[0] {
                    if i + delimiter.count > n, !final { break scanning }
                    if i + delimiter.count <= n, buffer[i..<(i + delimiter.count)].elementsEqual(delimiter) {
                        emit(until: i, into: &out)
                        i += delimiter.count
                        start = i
                        continue
                    }
                }
                switch c {
                case UInt8(ascii: "'"), UInt8(ascii: "\""), UInt8(ascii: "`"):
                    mode = .quote(c)
                    mark(i)
                    i += 1
                case UInt8(ascii: "#"):
                    mode = .line
                    i += 1
                case UInt8(ascii: "-"):
                    if i + 2 >= n, !final { break scanning }
                    if i + 1 < n, buffer[i + 1] == UInt8(ascii: "-"), i + 2 >= n || buffer[i + 2] <= 32 { mode = .line; i += 2 } else { mark(i); i += 1 }
                case UInt8(ascii: "/"):
                    if i + 2 >= n, !final { break scanning }
                    if i + 1 < n, buffer[i + 1] == UInt8(ascii: "*") {
                        // "/*! … */" ve "/*+ … */" sunucunun çalıştırdığı açıklamalardır.
                        if i + 2 < n, buffer[i + 2] == UInt8(ascii: "!") || buffer[i + 2] == UInt8(ascii: "+") { mark(i) }
                        mode = .block
                        i += 2
                    } else { mark(i); i += 1 }
                default:
                    mark(i)
                    i += 1
                }
            }
        }
        if final {
            emit(until: n, into: &out)
            start = n
            i = n
            mode = .code
        }
        if start > 0 {
            buffer.removeFirst(start)
            base += start
            i -= start
            first = max(first - start, 0)
            start = 0
        }
        scan = max(i, 0)
        return out
    }
}

/// CSV okuyucu: tırnaklı alanlar, alan içi satır sonları, parça parça besleme.
nonisolated struct CSVParser {
    var delimiter: UInt8

    private var field: [UInt8] = []
    private var row: [String?] = []
    private var inQuotes = false, sawQuote = false, wasQuoted = false, skipsLineFeed = false, isFirst = true

    init(delimiter: UInt8 = UInt8(ascii: ",")) { self.delimiter = delimiter }

    /// İlk satırlardan ayırıcıyı tahmin eder: virgül, noktalı virgül, sekme ya da dikey çizgi.
    static func detect(_ sample: some Sequence<UInt8>) -> UInt8 {
        var counts: [UInt8: Int] = [:], inQuotes = false, lines = 0
        for c in sample {
            if c == UInt8(ascii: "\"") { inQuotes.toggle() }
            guard !inQuotes else { continue }
            if c == 10 { lines += 1; if lines >= 5 { break } }
            if [UInt8(ascii: ","), UInt8(ascii: ";"), 9, UInt8(ascii: "|")].contains(c) { counts[c, default: 0] += 1 }
        }
        return counts.max { ($0.value, -Int($0.key)) < ($1.value, -Int($1.key)) }?.key ?? UInt8(ascii: ",")
    }

    private mutating func endField() {
        // Tırnaksız boş alan "değer yok" demektir; tırnaklı boş alan boş yazıdır.
        row.append(field.isEmpty && !wasQuoted ? nil : String(decoding: field, as: UTF8.self))
        field.removeAll(keepingCapacity: true)
        wasQuoted = false
    }

    private mutating func endRow(_ out: inout [[String?]]) {
        endField()
        if row.count > 1 || row[0] != nil { out.append(row) }
        row = []
    }

    /// Tamamlanan satırlar. Tırnaksız boş alanlar nil gelir.
    mutating func feed(_ bytes: some Sequence<UInt8>) -> [[String?]] {
        var out: [[String?]] = []
        for c in bytes {
            if isFirst, field.count < 3, row.isEmpty, !inQuotes {
                // Baştaki UTF-8 imi (BOM) veri değildir.
                field.append(c)
                if field == [0xEF, 0xBB, 0xBF] { field = []; isFirst = false; continue }
                if field.elementsEqual([0xEF, 0xBB, 0xBF].prefix(field.count)) { continue }
                let held = field
                field = []
                isFirst = false
                for b in held { take(b, &out) }
                continue
            }
            isFirst = false
            take(c, &out)
        }
        return out
    }

    private mutating func take(_ c: UInt8, _ out: inout [[String?]]) {
        if inQuotes {
            if sawQuote {
                sawQuote = false
                if c == UInt8(ascii: "\"") { field.append(c); return }
                inQuotes = false
            } else if c == UInt8(ascii: "\"") { sawQuote = true; return } else { field.append(c); return }
        }
        if c == 10, skipsLineFeed { skipsLineFeed = false; return }
        skipsLineFeed = false
        switch c {
        case UInt8(ascii: "\"") where field.isEmpty && !wasQuoted:
            inQuotes = true
            wasQuoted = true
        case delimiter: endField()
        case 13:
            endRow(&out)
            skipsLineFeed = true
        case 10: endRow(&out)
        default: field.append(c)
        }
    }

    mutating func finish() -> [[String?]] {
        var out: [[String?]] = []
        if isFirst, !field.isEmpty {
            let held = field
            field = []
            isFirst = false
            for b in held { take(b, &out) }
        }
        if !field.isEmpty || !row.isEmpty || wasQuoted { endRow(&out) }
        return out
    }
}
