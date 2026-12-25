import AppKit
import UniformTypeIdentifiers

/// Safari'nin (ve diğer tarayıcıların) dışa aktardığı "Netscape" biçimli HTML dosyasını okur.
enum BookmarkHTML {
    struct Result {
        var items: [Bookmark] = []
        /// http/https/file olmayan (ör. javascript:) atlanan kayıtlar.
        var skipped = 0
        /// Chrome'un dosyaya koyduğu site ikonları (PNG).
        var icons: [String: Data] = [:]
        var linkCount: Int { items.reduce(0) { $0 + $1.linkCount } }
    }

    static func parse(_ html: String) -> Result {
        // Çubuğun kendisini anlatan klasör; içindekiler doğrudan çubuğa konur.
        struct Open { var title: String?; var isBar = false; var children: [Bookmark] = [] }

        var result = Result()
        var stack = [Open()]
        var pending: Open?                       // <H3> görüldü, <DL> bekleniyor
        var rest = Substring(html)

        func close() {
            let done = stack.removeLast()
            // Başlıksız <DL> ve çubuk klasörü şeffaftır; boş klasörler alınmaz.
            if let title = done.title, !(done.isBar && stack.allSatisfy { $0.title == nil }) {
                if !done.children.isEmpty { stack[stack.count - 1].children.append(.folder(title, done.children)) }
            } else {
                stack[stack.count - 1].children += done.children
            }
        }

        while let start = rest.firstIndex(of: "<") {
            rest = rest[start...]
            if rest.hasPrefix("<!--") {
                guard let end = rest.range(of: "-->") else { break }
                rest = rest[end.upperBound...]
                continue
            }
            guard let end = tagEnd(rest) else { break }
            let tag = rest[rest.index(after: rest.startIndex)..<end]
            rest = rest[rest.index(after: end)...]

            switch tag.prefix(while: { !$0.isWhitespace && $0 != ">" }).lowercased() {
            case "h3":
                let title = text(until: "</h3", in: &rest)
                let isBar = attribute("personal_toolbar_folder", in: tag) != nil
                    || barNames.contains(title.lowercased(with: Locale(identifier: "en")))
                pending = Open(title: title.isEmpty ? "Adsız klasör" : title, isBar: isBar)
            case "dl":
                stack.append(pending ?? Open())
                pending = nil
            case "/dl":
                if stack.count > 1 { close() }
            case "a":
                pending = nil
                guard let href = attribute("href", in: tag) else { continue }
                let title = text(until: "</a", in: &rest)
                if let url = URL(string: href), ["http", "https", "file"].contains(url.scheme?.lowercased()) {
                    stack[stack.count - 1].children.append(.link(title.isEmpty ? url.host() ?? href : title, url))
                    if let host = url.host(), result.icons[host] == nil, let icon = attribute("icon", in: tag), icon.hasPrefix("data:image/"),
                       let comma = icon.firstIndex(of: ","), let data = Data(base64Encoded: String(icon[icon.index(after: comma)...])) {
                        result.icons[host] = data
                    }
                } else {
                    result.skipped += 1
                }
            default:
                break
            }
        }
        while stack.count > 1 { close() }
        result.items = stack[0].children
        return result
    }

    /// Safari, Chrome ve öbür tarayıcıların okuyabildiği dosya.
    static func write(_ items: [Bookmark]) -> String {
        func safe(_ s: String) -> String {
            s.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
        }
        func list(_ items: [Bookmark], _ indent: String) -> String {
            items.map { b in
                if let children = b.children {
                    return "\(indent)<DT><H3>\(safe(b.displayName))</H3>\n\(indent)<DL><p>\n\(list(children, indent + "    "))\(indent)</DL><p>\n"
                }
                return b.url.map { "\(indent)<DT><A HREF=\"\(safe($0.absoluteString))\">\(safe(b.displayName))</A>\n" } ?? ""
            }.joined()
        }
        return """
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
            <TITLE>Bookmarks</TITLE>
            <H1>Bookmarks</H1>
            <DL><p>
                <DT><H3 PERSONAL_TOOLBAR_FOLDER="true">Yer İşaretleri Çubuğu</H3>
                <DL><p>
            \(list(items, "        "))    </DL><p>
            </DL><p>

            """
    }

    private static let barNames: Set = [
        "favorites", "favoriler", "favorites bar", "favoriler çubuğu", "bookmarks bar", "yer işaretleri çubuğu", "yer işareti çubuğu",
    ]

    /// Tırnak içindeki ">" işaretlerini atlayarak etiketin sonunu bulur.
    private static func tagEnd(_ s: Substring) -> Substring.Index? {
        var quote: Character?
        for i in s.indices {
            let c = s[i]
            if let q = quote { if c == q { quote = nil } }
            else if c == ">" { return i }
            else if c == "\"" { quote = c }
        }
        return nil
    }

    private static func attribute(_ name: String, in tag: Substring) -> String? {
        guard let r = tag.range(of: "\\s\(name)\\s*=\\s*\"[^\"]*\"", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let match = tag[r]
        let open = match.firstIndex(of: "\"")!
        return decode(match[match.index(after: open)...].dropLast())
    }

    private static func text(until close: String, in rest: inout Substring) -> String {
        guard let r = rest.range(of: close, options: .caseInsensitive) else { return "" }
        let raw = rest[..<r.lowerBound]
        rest = rest[r.lowerBound...]
        let plain = raw.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        return decode(Substring(plain)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func decode(_ s: Substring) -> String {
        guard s.contains("&") else { return String(s) }
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        var out = ""
        var rest = s
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            rest = rest[amp...]
            if let semi = rest.prefix(12).firstIndex(of: ";") {
                let name = rest[rest.index(after: amp)..<semi]
                var value = named[name.lowercased()]
                if value == nil, name.hasPrefix("#") {
                    let digits = name.dropFirst()
                    let code = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                    value = code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                }
                if let value {
                    out += value
                    rest = rest[rest.index(after: semi)...]
                    continue
                }
            }
            out += "&"
            rest = rest.dropFirst()
        }
        return out + rest
    }
}

/// Dosya seçtirip içe ve dışa aktarır.
enum BookmarkImporter {
    static func run(into browser: Browser) {
        let panel = NSOpenPanel()
        panel.title = "Yer İşaretlerini İçe Aktar"
        panel.message = "Chrome, Safari ya da başka bir tarayıcıdan dışa aktardığın HTML dosyasını seç."
        panel.prompt = "İçe Aktar"
        panel.allowedContentTypes = [.html]
        panel.directoryURL = .documentsDirectory
        guard panel.runModal() == .OK, let file = panel.url else { return }

        guard let data = try? Data(contentsOf: file) else {
            browser.message = "Dosya okunamadı."
            return
        }
        let result = BookmarkHTML.parse(String(decoding: data, as: UTF8.self))
        guard result.linkCount > 0 else {
            browser.message = "Bu dosyada yer işareti bulunamadı."
            return
        }
        var replacing = false
        if !browser.bookmarks.items.isEmpty {
            let a = NSAlert()
            a.messageText = "\(result.linkCount) yer işareti bulundu"
            a.informativeText = "Eldekilerin yanına eklensin mi, yoksa onların yerine mi geçsin? Eklersen zaten kayıtlı adresler atlanır. Değiştirirsen şu anki yer işaretlerin silinir."
            a.addButton(withTitle: "Ekle")
            a.addButton(withTitle: "Değiştir").hasDestructiveAction = true
            a.addButton(withTitle: "Vazgeç")
            switch a.runModal() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn: replacing = true
            default: return
            }
        }
        add(result, to: browser, replacing: replacing)
    }

    static func add(_ result: BookmarkHTML.Result, to browser: Browser, replacing: Bool) {
        let store = browser.bookmarks
        let new = replacing ? result.items : store.new(in: result.items)
        let count = new.reduce(0) { $0 + $1.linkCount }, known = result.linkCount - count
        if replacing || !new.isEmpty { store.replaceAll(with: replacing ? new : store.items + new) }
        browser.favicons.add(result.icons)
        // Kayıt hatası varsa o mesajın üstüne yazma.
        guard browser.message == nil else { return }
        browser.message = [count > 0 ? "\(count) yer işareti alındı." : "Yeni yer işareti yok.",
                           known > 0 ? "Zaten kayıtlı \(known) adres atlandı." : nil,
                           result.skipped > 0 ? "Web adresi olmayan \(result.skipped) kayıt atlandı." : nil].compactMap(\.self).joined(separator: " ")
    }

    static func export(from browser: Browser) {
        let panel = NSSavePanel()
        panel.title = "Yer İşaretlerini Dışa Aktar"
        panel.prompt = "Kaydet"
        panel.allowedContentTypes = [.html]
        panel.directoryURL = .documentsDirectory
        panel.nameFieldStringValue = "WoxBrowser Yer İşaretleri.html"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do { try Data(BookmarkHTML.write(browser.bookmarks.items).utf8).write(to: file, options: .atomic) } catch {
            browser.message = "Dosya kaydedilemedi: \(error.localizedDescription)"
        }
    }
}
