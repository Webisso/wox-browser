import AppKit
import CryptoKit
import Observation

/// "1.2.10" gibi bir sürüm; baştaki "v" atılır.
struct AppVersion: Comparable, CustomStringConvertible {
    let parts: [Int]

    init?(_ text: String) {
        let t = text.hasPrefix("v") ? String(text.dropFirst()) : text
        let p = t.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...4).contains(p.count), p.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        parts = p.compactMap(\.self)
    }

    var description: String { parts.map(String.init).joined(separator: ".") }

    private func part(_ i: Int) -> Int { i < parts.count ? parts[i] : 0 }
    static func < (a: Self, b: Self) -> Bool {
        for i in 0..<4 where a.part(i) != b.part(i) { return a.part(i) < b.part(i) }
        return false
    }
    static func == (a: Self, b: Self) -> Bool { !(a < b) && !(b < a) }
}

/// Yayınlanmış bir sürüm.
struct AppRelease: Equatable {
    let version: AppVersion
    let notes: String
    let page: URL
    let file: URL
    let size: Int
    /// DMG'nin SHA-256 özeti (küçük harfli onaltılık).
    let digest: String

    /// GitHub'ın "son sürüm" cevabı. Doğrulanamayacak (özetsiz) bir dosya kabul edilmez.
    static func parse(_ data: Data) throws -> AppRelease {
        struct Reply: Decodable {
            struct Asset: Decodable { let name: String; let size: Int; let digest: String?; let browser_download_url: URL }
            let tag_name: String
            let body: String?
            let html_url: URL
            let assets: [Asset]
        }
        let r = try JSONDecoder().decode(Reply.self, from: data)
        guard let version = AppVersion(r.tag_name), let a = r.assets.first(where: { $0.name.hasSuffix(".dmg") }),
              let digest = a.digest?.lowercased(), digest.hasPrefix("sha256:"), digest.count == 71 else { throw UpdateError("Yeni sürümün dosyası bulunamadı.") }
        return AppRelease(version: version, notes: r.body ?? "", page: r.html_url, file: a.browser_download_url, size: a.size, digest: String(digest.dropFirst(7)))
    }
}

struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Yeni sürümü GitHub'dan bulur, indirir, doğrular ve uygulamanın yerine koyar.
@Observable
final class Updater {
    enum Phase: Equatable {
        case idle, checking, upToDate, available, downloading(Double), installing, installed, failed(String)
    }

    static let repository = URL(string: "https://github.com/Webisso/wox-browser")!
    static let feed = URL(string: "https://api.github.com/repos/Webisso/wox-browser/releases/latest")!

    /// Yalnızca bizim Developer ID sertifikamızla imzalanan sürüm kurulur; GitHub hesabı ele geçse bile sahtesi kurulmaz.
    nonisolated static let requirement = #"anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = "7G26V976NQ""#

    private(set) var phase = Phase.idle
    private(set) var release: AppRelease?
    let current: AppVersion

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let feed: URL
    @ObservationIgnored private let app: URL
    @ObservationIgnored private let bundleID: String
    @ObservationIgnored private let requirement: String
    @ObservationIgnored private var work: Task<Void, Never>?

    init(settings: AppSettings, feed: URL = Updater.feed, app: URL = Bundle.main.bundleURL,
         bundleID: String = Bundle.main.bundleIdentifier ?? "", current: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
         requirement: String = Updater.requirement) {
        self.requirement = requirement
        self.settings = settings
        self.feed = feed
        self.app = app
        self.bundleID = bundleID
        self.current = current.flatMap(AppVersion.init) ?? AppVersion("0")!
    }

    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    /// Açılışta sorulacak yeni sürüm var mı? Hata ve atlanan sürüm sessizce geçilir.
    func checkAtLaunch() async -> Bool {
        guard settings.values.checksForUpdates, app.pathExtension == "app" else { return false }
        await check()
        if case .failed = phase { phase = .idle }
        return phase == .available && release?.version.description != settings.values.skippedVersion
    }

    func check() async {
        guard !isBusy, phase != .installed else { return }
        phase = .checking
        do {
            let (data, status) = try await Self.load(feed)
            if status == 404 { release = nil; phase = .upToDate; return }     // henüz yayın yok
            guard status == 200 else { throw UpdateError(status == 403 || status == 429 ? "GitHub çok sık sorulduğu için cevap vermedi. Biraz sonra yeniden dene." : "Güncelleme bilgisi alınamadı (\(status)).") }
            let r = try AppRelease.parse(data)
            release = r.version > current ? r : nil
            phase = release == nil ? .upToDate : .available
        } catch { phase = .failed(Self.text(error)) }
    }

    func skip() {
        settings.values.skippedVersion = release?.version.description ?? ""
        phase = .idle
    }

    /// `finish` yeni sürüm yerine konunca çağrılır.
    func install(then finish: @escaping @MainActor () -> Void = { Updater.restart() }) {
        guard let release, !isBusy, phase != .installed else { return }
        phase = .downloading(0)
        work = Task {
            do {
                try await run(release)
                phase = .installed
                finish()
            } catch {
                phase = Task.isCancelled ? .available : .failed(Self.text(error))
            }
        }
    }

    /// Yalnızca indirme sırasında durdurulabilir.
    func cancel() { if case .downloading = phase { work?.cancel() } }

    // MARK: Kurulum

    private func run(_ release: AppRelease) async throws {
        let fm = FileManager.default
        // macOS, karantinadaki uygulamayı salt okunur geçici bir yerden çalıştırabilir.
        guard !app.path.contains("/AppTranslocation/"), fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw UpdateError("WoxBrowser bulunduğu yerde güncellenemiyor. Uygulamalar klasörüne taşıyıp yeniden aç.")
        }
        let folder = fm.temporaryDirectory.appending(path: "wox-guncelleme-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let dmg = folder.appending(path: "WoxBrowser.dmg")
        try await download(release, to: dmg)
        try Task.checkCancellation()
        phase = .installing
        guard try await Self.sha256(of: dmg) == release.digest else { throw UpdateError("İndirilen dosya bozuk ya da değiştirilmiş; kurulmadı.") }

        let disk = folder.appending(path: "disk")
        try await Self.tool("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", disk.path])
        // Aynı diskte hazırlanır ki değiştirme tek adımda olsun.
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fm.removeItem(at: staging) }
        let fresh = staging.appending(path: app.lastPathComponent)
        do {
            try await Self.tool("/usr/bin/ditto", [disk.appending(path: "WoxBrowser.app").path, fresh.path])
        } catch {
            try? await Self.tool("/usr/bin/hdiutil", ["detach", disk.path, "-force"])
            throw error
        }
        try? await Self.tool("/usr/bin/hdiutil", ["detach", disk.path, "-force"])

        let info = NSDictionary(contentsOf: fresh.appending(path: "Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == bundleID,
              (info?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init) == release.version else { throw UpdateError("İndirilen uygulama beklenen sürüm değil; kurulmadı.") }
        do { try await Self.tool("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=\(requirement)", fresh.path]) } catch {
            throw UpdateError("İndirilen uygulamanın imzası WoxBrowser'a ait değil; kurulmadı.")
        }
        do { _ = try fm.replaceItemAt(app, withItemAt: fresh) } catch {
            throw UpdateError("Yeni sürüm yerine konamadı: \(error.localizedDescription)")
        }
    }

    private func download(_ release: AppRelease, to target: URL) async throws {
        let holder = TaskHolder()
        let progress = Task {
            while !Task.isCancelled {
                if let p = holder.task?.progress.fractionCompleted, case .downloading = phase { phase = .downloading(p) }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { progress.cancel() }
        var request = URLRequest(url: release.file)
        request.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await Self.session.download(for: request, delegate: holder)
        defer { try? FileManager.default.removeItem(at: file) }
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw UpdateError("Yeni sürüm indirilemedi (\(status)).") }
        try FileManager.default.moveItem(at: file, to: target)
    }

    private nonisolated final class TaskHolder: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: URLSessionTask?
        var task: URLSessionTask? { lock.withLock { stored } }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { lock.withLock { stored = task } }
    }

    private static let session = URLSession(configuration: .ephemeral)

    private static func load(_ url: URL) async throws -> (Data, Int) {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.setValue("Mozilla/5.0 (Macintosh)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: r)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 200)
    }

    private static func text(_ error: Error) -> String {
        guard let e = error as? URLError else { return error.localizedDescription }
        return e.code == .notConnectedToInternet ? "İnternet bağlantısı yok." : "GitHub'a ulaşılamadı. Bağlantını kontrol edip yeniden dene."
    }

    @concurrent nonisolated static func sha256(of file: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @concurrent nonisolated private static func tool(_ path: String, _ arguments: [String]) async throws {
        let p = Process()
        p.executableURL = URL(filePath: path)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            p.terminationHandler = { _ in c.resume() }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume(throwing: error) }
        }
        guard p.terminationStatus == 0 else { throw UpdateError("Kurulum tamamlanamadı (\(URL(filePath: path).lastPathComponent)).") }
    }

    // MARK: Yeniden başlatma

    /// Bu uygulama kapanınca yenisini açar. Kullanıcı kapatmaktan vazgeçerse iki dakika sonra bekleme biter;
    /// yeni sürüm bir sonraki açılışta gelir.
    static func restart() {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sh")
        let script = #"pid=$1; app=$2; shift 2; i=0; while kill -0 "$pid" 2>/dev/null; do i=$((i+1)); [ $i -gt 600 ] && exit; sleep 0.2; done; exec /usr/bin/open -n "$app" --args "$@""#
        p.arguments = ["-c", script, "wox", String(getpid()), Bundle.main.bundlePath] + CommandLine.arguments.dropFirst()
        guard (try? p.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}
