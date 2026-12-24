import SwiftUI

/// Claude yanıtlarında kullanılan kadar Markdown.
nonisolated enum Markdown {
    enum Block: Equatable {
        case paragraph(String), heading(Int, String), quote(String), rule
        case item(level: Int, marker: String, text: String)
        case code(language: String, text: String)
        case table([[String]])
    }

    static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = [], paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var i = 0
        while i < lines.count {
            let line = lines[i], indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let t = line.trimmingCharacters(in: .whitespaces)
            i += 1
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = t.prefix { $0 == t.first }
                var code: [String] = []
                // Yanıt yazılırken kapanışı henüz gelmemiş olabilir.
                while i < lines.count {
                    let c = lines[i].trimmingCharacters(in: .whitespaces)
                    i += 1
                    if c.hasPrefix(fence), c.allSatisfy({ $0 == fence.first }) { break }
                    code.append(dropIndent(lines[i - 1], indent))
                }
                blocks.append(.code(language: t.dropFirst(fence.count).trimmingCharacters(in: .whitespaces), text: code.joined(separator: "\n")))
            } else if t.isEmpty {
                flush()
            } else if let m = t.wholeMatch(of: /(#{1,6})\s+(.+?)\s*#*/) {
                flush()
                blocks.append(.heading(m.1.count, String(m.2)))
            } else if t.wholeMatch(of: /(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/) != nil {
                flush()
                blocks.append(.rule)
            } else if t.hasPrefix(">") {
                flush()
                var quote = [t]
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quote.append(lines[i].trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.quote(quote.map { $0.dropFirst().trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")))
            } else if let m = t.wholeMatch(of: /([-*+]|\d{1,9}[.)])\s+(.*)/) {
                flush()
                let bullet = m.1.first?.isNumber == true ? String(m.1) : "•"
                blocks.append(.item(level: min(indent / 2, 5), marker: bullet, text: String(m.2)))
            } else if t.hasPrefix("|"), i < lines.count, isDivider(lines[i]) {
                flush()
                var rows = [cells(t)]
                i += 1
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(cells(lines[i]))
                    i += 1
                }
                let width = rows[0].count
                blocks.append(.table(rows.map { Array(($0 + Array(repeating: "", count: width)).prefix(width)) }))
            } else if indent >= 2, paragraph.isEmpty, case .item(let level, let marker, let old) = blocks.last, !lines[i - 2].trimmingCharacters(in: .whitespaces).isEmpty {
                blocks[blocks.count - 1] = .item(level: level, marker: marker, text: old + "\n" + t)     // maddenin devamı
            } else {
                paragraph.append(t)
            }
        }
        flush()
        return blocks
    }

    private static func dropIndent(_ line: String, _ n: Int) -> String {
        String(line.dropFirst(min(n, line.prefix { $0 == " " }.count)))
    }

    private static func isDivider(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).wholeMatch(of: /\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?/) != nil
    }

    private static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "\u{1}")
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.split(separator: "|", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{1}", with: "|")
        }
    }

    /// Kalın, italik, kod ve bağlantılar.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        var s = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        for run in s.runs {
            if run.inlinePresentationIntent?.contains(.code) == true { s[run.range].backgroundColor = .gray.opacity(0.18) }
            // Yanıttaki bir bağlantı yalnızca web sayfası açabilsin.
            if let link = run.link, !["http", "https"].contains(link.scheme?.lowercased()) { s[run.range].link = nil }
        }
        return s
    }
}

/// `text` değişmedikçe yeniden çizilmez.
struct MarkdownView: View, Equatable {
    let text: String

    nonisolated static func == (a: Self, b: Self) -> Bool { a.text == b.text }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(Markdown.parse(text).enumerated()), id: \.offset) { view($1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(_ block: Markdown.Block) -> some View {
        switch block {
        case .paragraph(let t): words(t)
        case .heading(let level, let t):
            words(t).font(.system(size: [19, 17, 15][min(level, 3) - 1], weight: .semibold)).padding(.top, 4)
        case .quote(let t):
            words(t).foregroundStyle(.secondary).padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(.quaternary).frame(width: 3) }
        case .rule: Divider()
        case .item(let level, let marker, let t):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(marker).foregroundStyle(.secondary).monospacedDigit()
                words(t)
            }
            .padding(.leading, CGFloat(level) * 16)
        case .code(let language, let t): CodeBlock(language: language, text: t)
        case .table(let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 7) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        GridRow { ForEach(Array(row.enumerated()), id: \.offset) { Text(Markdown.inline($1)).fontWeight(i == 0 ? .semibold : .regular).frame(maxWidth: 260, alignment: .leading) } }
                        if i == 0 { Divider() }
                    }
                }
                .textSelection(.enabled).padding(.bottom, 6)
            }
        }
    }

    private func words(_ t: String) -> some View {
        Text(Markdown.inline(t)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

private struct CodeBlock: View {
    let language: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "kod" : language).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                CopyButton(text: text)
            }
            .padding(.leading, 12).padding(.trailing, 4).frame(height: 28)
            ScrollView(.horizontal) {
                Text(text).font(.system(size: 12, design: .monospaced)).lineSpacing(2).textSelection(.enabled)
                    .fixedSize().padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        IconButton(copied ? "checkmark" : "doc.on.doc", copied ? "Kopyalandı" : "Kopyala") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
        .controlSize(.small).foregroundStyle(.secondary).scaleEffect(0.85)
    }
}
