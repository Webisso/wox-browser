import Foundation

/// Adres çubuğuna yazılanı ya bir adrese ya da aramaya çevirir.
enum AddressParser {
    static func url(for input: String, engine: SearchEngine = .google) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let lower = text.lowercased()
        if let url = URL(string: lower), let page = InternalPage.clean(url) { return page }
        if ["http://", "https://", "file://", "about:"].contains(where: lower.hasPrefix) {
            return URL(string: text) ?? searchURL(for: text, engine: engine)
        }
        if let file = filePath(text) { return file }
        if let url = bareAddress(text) { return url }
        return searchURL(for: text, engine: engine)
    }

    /// "/Users/…/belge.pdf" ve "~/belge.pdf" gibi yollar. Terminalden kopyalanan tırnaklı ve ters bölülü biçimler de olur.
    private static func filePath(_ text: String) -> URL? {
        var path = text
        if let q = path.first, "'\"".contains(q), path.count > 2, path.last == q { path = String(path.dropFirst().dropLast()) }
        guard path.hasPrefix("/") && !path.hasPrefix("//") || path.hasPrefix("~/") else { return nil }
        path = (path as NSString).expandingTildeInPath
        // Olduğu gibi duran dosya önceliklidir; hiçbiri yoksa sekmede "bulunamadı" görünür.
        let forms = [path, path.replacing(/\\(.)/) { String($0.1) }, path.removingPercentEncoding ?? path]
        return URL(filePath: forms.first { FileManager.default.fileExists(atPath: $0) } ?? path)
    }

    static func searchURL(for query: String, engine: SearchEngine) -> URL? {
        encoded(query).flatMap { URL(string: engine.prefix + $0) }
    }

    /// "+" ve "&" aramada anlam değiştirir; bu yüzden harf ve rakam dışını kodluyoruz.
    static func encoded(_ query: String) -> String? {
        let safe = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: "\u{0}"..."\u{7F}"))
            .union(CharacterSet(charactersIn: "-._~"))
        return query.addingPercentEncoding(withAllowedCharacters: safe)
    }

    /// "ornek.com/yol", "localhost:3000", "192.168.1.1" gibi şemasız adresler.
    private static func bareAddress(_ text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace) else { return nil }
        let hostAndPort = text.prefix { !"/?#".contains($0) }
        guard !hostAndPort.contains("@") else { return nil }
        let parts = hostAndPort.split(separator: ":", omittingEmptySubsequences: false)
        guard let host = parts.first, !host.isEmpty, parts.count <= 2 else { return nil }

        let hasPort = parts.count == 2
        if hasPort, UInt16(parts[1]) == nil { return nil }

        if host.lowercased() == "localhost" || isIPv4(host) || (hasPort && !host.contains(".")) {
            return URL(string: "http://\(text)")
        }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
              labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }),
              let tld = labels.last, tld.count >= 2, tld.contains(where: \.isLetter)
        else { return nil }
        return URL(string: "https://\(text)")
    }

    private static func isIPv4(_ host: Substring) -> Bool {
        let p = host.split(separator: ".", omittingEmptySubsequences: false)
        return p.count == 4 && p.allSatisfy { UInt8($0) != nil }
    }
}
