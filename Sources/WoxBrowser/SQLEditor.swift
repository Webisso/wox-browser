import AppKit
import SwiftUI

/// SQL metnini renklendirmek için parçalara ayırır.
nonisolated enum SQLSyntax {
    enum Kind { case keyword, function, string, comment, number, name }

    static let keywords: Set<String> = [
        "ADD", "AFTER", "ALL", "ALTER", "ANALYZE", "AND", "AS", "ASC", "AUTO_INCREMENT", "BEGIN", "BETWEEN", "BY", "CALL", "CASCADE", "CASE", "CHANGE", "CHARACTER",
        "CHARSET", "CHECK", "COLLATE", "COLUMN", "COMMENT", "COMMIT", "CONSTRAINT", "CREATE", "CROSS", "DATABASE", "DATABASES", "DEFAULT", "DELETE", "DELIMITER", "DESC",
        "DESCRIBE", "DISTINCT", "DIV", "DROP", "DUPLICATE", "ELSE", "END", "ENGINE", "EXISTS", "EXPLAIN", "FALSE", "FOREIGN", "FROM", "FULL", "FUNCTION", "GRANT",
        "GROUP", "HAVING", "IF", "IGNORE", "IN", "INDEX", "INNER", "INSERT", "INTERVAL", "INTO", "IS", "JOIN", "KEY", "KEYS", "KILL", "LEFT", "LIKE", "LIMIT", "LOCK",
        "MODIFY", "NOT", "NULL", "OFFSET", "ON", "OPTIMIZE", "OR", "ORDER", "OUTER", "PARTITION", "PRIMARY", "PROCEDURE", "PROCESSLIST", "REFERENCES", "REGEXP", "RENAME",
        "REPLACE", "RETURNS", "REVOKE", "RIGHT", "ROLLBACK", "SAVEPOINT", "SCHEMA", "SELECT", "SET", "SHOW", "START", "STATUS", "TABLE", "TABLES", "TEMPORARY", "THEN",
        "TO", "TRANSACTION", "TRIGGER", "TRUE", "TRUNCATE", "UNION", "UNIQUE", "UNLOCK", "UNSIGNED", "UPDATE", "USE", "USING", "VALUES", "VARIABLES", "VIEW", "WHEN",
        "WHERE", "WITH", "XOR",
        "BIGINT", "BINARY", "BIT", "BLOB", "BOOLEAN", "CHAR", "DATE", "DATETIME", "DECIMAL", "DOUBLE", "ENUM", "FLOAT", "INT", "INTEGER", "JSON", "LONGBLOB", "LONGTEXT",
        "MEDIUMINT", "MEDIUMTEXT", "SMALLINT", "TEXT", "TIME", "TIMESTAMP", "TINYINT", "VARBINARY", "VARCHAR", "YEAR",
    ]
    static let functions: Set<String> = [
        "ABS", "AVG", "CAST", "CEIL", "COALESCE", "CONCAT", "CONCAT_WS", "CONVERT", "COUNT", "CURDATE", "CURRENT_TIMESTAMP", "DATE_ADD", "DATE_FORMAT", "DATE_SUB",
        "DATEDIFF", "FLOOR", "FOUND_ROWS", "GREATEST", "GROUP_CONCAT", "HEX", "IFNULL", "JSON_EXTRACT", "JSON_OBJECT", "LAST_INSERT_ID", "LEAST", "LENGTH", "LOWER",
        "LPAD", "LTRIM", "MAX", "MD5", "MIN", "NOW", "NULLIF", "RAND", "ROUND", "ROW_COUNT", "RPAD", "RTRIM", "SHA1", "SHA2", "SUBSTRING", "SUM", "TRIM", "UNHEX",
        "UNIX_TIMESTAMP", "UPPER", "UUID", "VERSION",
    ]

    static func tokens(_ s: NSString) -> [(range: NSRange, kind: Kind)] {
        var out: [(NSRange, Kind)] = []
        let n = s.length
        var i = 0
        func at(_ j: Int) -> unichar { j < n ? s.character(at: j) : 0 }
        func isWord(_ c: unichar) -> Bool { (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 95 || c > 127 }
        while i < n {
            let c = at(i), start = i
            switch c {
            case 45 where at(i + 1) == 45 && (at(i + 2) <= 32), 35:     // "-- " ve "#"
                while i < n, at(i) != 10 { i += 1 }
                out.append((NSRange(location: start, length: i - start), .comment))
            case 47 where at(i + 1) == 42:      // "/*"
                i += 2
                while i < n, !(at(i) == 42 && at(i + 1) == 47) { i += 1 }
                i = min(i + 2, n)
                out.append((NSRange(location: start, length: i - start), .comment))
            case 39, 34, 96:        // ' " `
                i += 1
                while i < n {
                    if at(i) == 92, c != 96 { i += 2; continue }
                    if at(i) == c {
                        if at(i + 1) == c { i += 2; continue }
                        i += 1
                        break
                    }
                    i += 1
                }
                i = min(i, n)
                out.append((NSRange(location: start, length: i - start), c == 96 ? .name : .string))
            case 48...57:
                while i < n, isWord(at(i)) || at(i) == 46 { i += 1 }
                out.append((NSRange(location: start, length: i - start), .number))
            case _ where isWord(c):
                while i < n, isWord(at(i)) { i += 1 }
                let word = s.substring(with: NSRange(location: start, length: i - start)).uppercased()
                if keywords.contains(word) { out.append((NSRange(location: start, length: i - start), .keyword)) }
                else if functions.contains(word), at(i) == 40 { out.append((NSRange(location: start, length: i - start), .function)) }
            default: i += 1
            }
        }
        return out
    }
}

/// SQL düzenleyici: renklendirme, ⌘↩ ile çalıştırma, Esc ile ad tamamlama.
struct SQLEditor: NSViewRepresentable {
    @Binding var text: String
    /// Tamamlamada önerilen tablo ve sütun adları.
    var words: [String] = []
    /// Seçili metin ve imlecin yeri (UTF-8 bayt).
    var onSelect: (String, Int) -> Void = { _, _ in }
    var onRun: (SQLQueryPane.Scope) -> Void = { _ in }
    var onSave: () -> Void = {}
    var isEditable = true
    var fontSize: CGFloat = 13

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = TextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.documentView = view
        view.coordinator = context.coordinator
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 8, height: 10)
        view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        view.textColor = .labelColor
        view.insertionPointColor = .labelColor
        view.setAccessibilityLabel("SQL sorgusu")
        view.string = text
        context.coordinator.view = view
        context.coordinator.highlight()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = context.coordinator.view else { return }
        view.isEditable = isEditable
        if view.string != text {
            view.string = text
            context.coordinator.highlight()
        }
    }

    final class TextView: NSTextView {
        weak var coordinator: Coordinator?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, let coordinator else { return super.performKeyEquivalent(with: event) }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if event.keyCode == 36 || event.keyCode == 76, flags == .command || flags == [.command, .shift] {
                coordinator.parent.onRun(flags.contains(.shift) ? .current : .all)
                return true
            }
            if flags == .command, event.charactersIgnoringModifiers == "s" {
                coordinator.parent.onSave()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func completions(forPartialWordRange range: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
            index.pointee = -1
            let part = (string as NSString).substring(with: range).lowercased()
            guard !part.isEmpty, let coordinator else { return [] }
            let names = coordinator.parent.words.filter { $0.lowercased().hasPrefix(part) }
            let upper = part.uppercased()
            let reserved = (SQLSyntax.keywords.union(SQLSyntax.functions)).filter { $0.hasPrefix(upper) }.sorted()
            var seen = Set<String>()
            return (names + reserved).filter { seen.insert($0.lowercased()).inserted }.prefix(40).map(\.self)
        }

        /// Ad tamamlamada nokta ve ters tırnak da ayırıcıdır ("tablo.süt" → "süt").
        override var rangeForUserCompletion: NSRange {
            let s = string as NSString, end = selectedRange().location
            var start = end
            while start > 0 {
                let c = s.character(at: start - 1)
                guard (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 95 || c > 127 else { break }
                start -= 1
            }
            return NSRange(location: start, length: end - start)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SQLEditor
        weak var view: TextView?

        init(_ parent: SQLEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            parent.text = view.string
            highlight()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view else { return }
            let s = view.string as NSString, r = view.selectedRange()
            let before = s.substring(to: min(r.location, s.length))
            parent.onSelect(r.length > 0 ? s.substring(with: r) : "", before.utf8.count)
        }

        func highlight() {
            guard let view, let storage = view.textStorage else { return }
            let s = view.string as NSString, all = NSRange(location: 0, length: s.length)
            let font = NSFont.monospacedSystemFont(ofSize: parent.fontSize, weight: .regular)
            storage.beginEditing()
            storage.setAttributes([.font: font, .foregroundColor: NSColor.labelColor], range: all)
            // Çok uzun metinde her tuşta renklendirmek yazmayı yavaşlatır.
            if s.length < 200_000 {
                for t in SQLSyntax.tokens(s) {
                    let color: NSColor = switch t.kind {
                    case .keyword: .systemBlue
                    case .function: .systemIndigo
                    case .string: .systemRed
                    case .comment: .secondaryLabelColor
                    case .number: .systemPurple
                    case .name: .systemTeal
                    }
                    storage.addAttribute(.foregroundColor, value: color, range: t.range)
                    if t.kind == .keyword { storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: parent.fontSize, weight: .semibold), range: t.range) }
                }
            }
            storage.endEditing()
            view.typingAttributes = [.font: font, .foregroundColor: NSColor.labelColor]
        }
    }
}
