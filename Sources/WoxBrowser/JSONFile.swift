import Foundation

/// Diskte tek bir JSON dosyası.
struct JSONFile<Value: Codable> {
    let url: URL

    /// Dosya yoksa nil. Okunamıyorsa üzerine yazılıp kaybolmasın diye kenara ayrılır.
    func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return value }
        let stamp = Int(Date().timeIntervalSince1970)
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("bozuk-\(stamp)"))
        return nil
    }

    func save(_ value: Value) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

enum AppFolder {
    /// ~/Library/Application Support/WoxBrowser; denemeler için `-dataDir <yol>` ile değişir.
    static var url: URL {
        if let custom = UserDefaults.standard.string(forKey: "dataDir") { return URL(filePath: custom) }
        return .applicationSupportDirectory.appending(path: "WoxBrowser")
    }
}
