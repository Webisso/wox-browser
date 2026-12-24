import Darwin
import Foundation
import Observation

/// Bu Mac'te çalışan bir geliştirme sunucusu.
struct LocalServer: Identifiable, Equatable, Sendable {
    let port: Int
    let pid: Int32
    /// Sunucunun çalıştığı klasörün adı; genelde projenin adıdır.
    let project: String
    let command: String
    var title: String?
    var scheme = "http"

    var id: Int { port }
    var url: URL { URL(string: "\(scheme)://localhost:\(port)/")! }
}

/// Dinlenen portları bulur ve web sunucusu olanları listeler.
@Observable
final class LocalServers {
    private(set) var servers: [LocalServer] = []
    /// Aynı süreç ve porta yalnızca bir kez istek atılır; nil: web sunucusu değil.
    @ObservationIgnored private var probed: [String: LocalServer?] = [:]
    @ObservationIgnored private var isRefreshing = false

    func refresh(force: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if force { probed = [:] }

        let found = await Self.listening()
        let new = found.filter { probed[key($0)] == nil }
        await withTaskGroup(of: (LocalServer, LocalServer?).self) { group in
            for s in new { group.addTask { (s, await Self.probe(s)) } }
            for await (s, result) in group { probed[key(s)] = .some(result) }
        }
        let list = found.compactMap { probed[key($0)] ?? nil }
        if list != servers { servers = list }
    }

    private func key(_ s: LocalServer) -> String { "\(s.pid):\(s.port)" }

    // MARK: Portları bulma

    /// Web olmadığı bilinen portlar (veritabanı, kuyruk, uzak masaüstü…); bunlara istek atmıyoruz.
    private nonisolated static let notWeb: Set<Int> = [
        22, 25, 53, 88, 389, 445, 465, 548, 587, 1433, 1521, 2181, 3306, 3307, 4369, 5432, 5433, 5672, 5900,
        6379, 6380, 9042, 9092, 9229, 11211, 27017, 27018, 33060,
    ]

    /// Uygulamaların iç portları listeyi doldurmasın; kapsayıcı araçları ise geliştirme sunucusu taşır.
    private nonisolated static let allowedApps = ["Docker", "OrbStack", "Rancher Desktop", "Podman Desktop", "Xcode", "MAMP", "Herd"]

    @concurrent nonisolated static func listening() async -> [LocalServer] {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/sbin/lsof")
        p.arguments = ["-nP", "-a", "-iTCP", "-sTCP:LISTEN", "-u", String(getuid()), "-F", "pcn"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parse(String(decoding: data, as: UTF8.self))
            .filter { !notWeb.contains($0.port) && $0.pid != getpid() && isDeveloperProcess(path(of: $0.pid)) }
            .map { LocalServer(port: $0.port, pid: $0.pid, project: folder(of: $0.pid), command: $0.command) }
    }

    /// lsof -F çıktısı: p<süreç>, c<komut>, n<adres:port>
    nonisolated static func parse(_ text: String) -> [(port: Int, pid: Int32, command: String)] {
        var pid: Int32 = 0, command = ""
        var seen: Set<Int> = []
        var result: [(port: Int, pid: Int32, command: String)] = []
        for line in text.split(separator: "\n") {
            let value = line.dropFirst()
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "c": command = String(value)
            case "n":
                // IPv4 ve IPv6 için aynı port iki kez gelir.
                if let port = value.split(separator: ":").last.flatMap({ Int($0) }), seen.insert(port).inserted {
                    result.append((port, pid, command))
                }
            default: break
            }
        }
        return result.sorted { $0.port < $1.port }
    }

    nonisolated static func isDeveloperProcess(_ path: String) -> Bool {
        if ["/System/", "/usr/libexec/", "/usr/sbin/"].contains(where: path.hasPrefix) { return false }
        // Uygulamaların arka plan yardımcıları (Figma, editör eklentileri…); Herd PHP'yi buradan çalıştırır.
        if let r = path.range(of: "/Library/Application Support/") { return path[r.upperBound...].hasPrefix("Herd") }
        guard let r = path.range(of: "/Applications/") else { return true }
        return allowedApps.contains { path[r.upperBound...].hasPrefix($0) }
    }

    private nonisolated static func path(of pid: Int32) -> String {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return n > 0 ? String(decoding: buffer.prefix(Int(n)), as: UTF8.self) : ""
    }

    private nonisolated static func folder(of pid: Int32) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "" }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path == "/" ? "" : (path as NSString).lastPathComponent
    }

    // MARK: Web sunucusu mu?

    private nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2
        c.timeoutIntervalForResource = 4
        c.connectionProxyDictionary = [:]
        return URLSession(configuration: c)
    }()

    private nonisolated static func probe(_ server: LocalServer) async -> LocalServer? {
        for scheme in ["http", "https"] {
            var s = server
            s.scheme = scheme
            guard let (data, response) = try? await session.data(from: s.url), let status = (response as? HTTPURLResponse)?.statusCode else { continue }
            // 400: çoğunlukla HTTPS portuna düz HTTP ile gidilmiştir.
            if scheme == "http", status == 400 { continue }
            // Valet gibi araçların genel sunucusu; projeler ad.test adresinden açılır.
            if server.port < 1024, status >= 400 { return nil }
            s.title = title(in: String(decoding: data.prefix(100_000), as: UTF8.self))
            return s
        }
        return nil
    }

    nonisolated static func title(in html: String) -> String? {
        guard let r = html.range(of: "<title[^>]*>[^<]+", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let t = html[r].drop { $0 != ">" }.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
