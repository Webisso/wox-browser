import Foundation
import Network
import Observation

/// Biten bir ölçüm.
nonisolated struct SpeedResult: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var date = Date.now
    /// Megabit / saniye
    var download: Double
    var upload: Double
    /// Milisaniye
    var ping: Double
    var jitter: Double
    /// Hat doluyken gecikme; yükselmesi oyun ve görüşmelerde takılma demektir.
    var busyPing: Double?
    var bytes: Int64
    var provider: String?
    var usedVPN = false
}

/// Cloudflare'in hız testi uçlarıyla (speed.cloudflare.com) indirme, yükleme ve gecikme ölçümü.
@Observable
final class SpeedTest {
    enum Phase: Equatable { case idle, ping, download, upload, done, failed(String) }

    private(set) var phase = Phase.idle
    private(set) var download: Double?
    private(set) var upload: Double?
    private(set) var ping: Double?
    private(set) var jitter: Double?
    private(set) var busyPing: Double?
    /// Süren aşamanın anlık hızları.
    private(set) var samples: [Double] = []
    private(set) var results: [SpeedResult] = []

    private(set) var local: LocalNetwork?
    private(set) var outside: PublicNetwork?
    private(set) var isLoadingInfo = false
    private(set) var infoError: String?

    @ObservationIgnored private let file: JSONFile<[SpeedResult]>?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored let base: URL
    /// Her yönün ölçüm süresi ve hesaba katılmayan ısınma, saniye.
    @ObservationIgnored var seconds = 10.0
    @ObservationIgnored var warmUp = 3.5
    /// Testlerde internete çıkılmaz.
    @ObservationIgnored var asksOutside = true

    init(file: JSONFile<[SpeedResult]>? = nil, base: URL = URL(string: "https://speed.cloudflare.com")!) {
        self.file = file
        self.base = base
    }

    var isRunning: Bool { [.ping, .download, .upload].contains(phase) }
    var current: Double { samples.last ?? 0 }

    func loadResults() {
        guard !hasLoaded else { return }
        hasLoaded = true
        results = file?.load() ?? []
    }

    /// Yedekten gelen ölçümler.
    func replaceResults(_ new: [SpeedResult]) { hasLoaded = true; results = new; save() }
    func clearResults() { results = []; save() }
    private func save() { do { try file?.save(results) } catch { NSLog("Hız testi geçmişi kaydedilemedi: \(error)") } }

    // MARK: Ölçüm

    func start(refreshing: Bool = false) {
        guard !isRunning else { return }
        loadResults()
        (download, upload, ping, jitter, busyPing, samples) = (nil, nil, nil, nil, nil, [])
        phase = .ping
        task = Task {
            do {
                if refreshing || outside == nil || local == nil { await loadInfo() }
                let calm = try await latency(count: 12)
                ping = calm.median
                jitter = calm.jitter
                phase = .download
                let down = try await transfer(.download)
                download = down.speed
                let curve = samples
                samples = []
                phase = .upload
                let up = try await transfer(.upload)
                upload = up.speed
                busyPing = [down.ping, up.ping].compactMap(\.self).max()
                samples = curve            // büyük sayı da indirme hızı
                phase = .done
                results.insert(SpeedResult(download: down.speed, upload: up.speed, ping: calm.median, jitter: calm.jitter, busyPing: busyPing,
                                           bytes: down.bytes + up.bytes, provider: outside?.provider, usedVPN: local?.usesVPN ?? false), at: 0)
                results = Array(results.prefix(20))
                save()
            } catch {
                guard !Task.isCancelled else { return }
                samples = []
                phase = .failed(Self.reason(error))
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        task?.cancel()
        samples = []
        phase = .idle
    }

    private static func reason(_ error: Error) -> String {
        if let e = error as? SpeedMeter.Refused { return "Test sunucusu isteği kabul etmedi (\(e.status)). Birkaç dakika sonra yeniden dene." }
        return (error as? URLError)?.code == .notConnectedToInternet ? "İnternet bağlantısı yok." : "Test sunucusuna ulaşılamadı. Bağlantını denetleyip yeniden dene."
    }

    private func transfer(_ way: SpeedMeter.Way) async throws -> (speed: Double, bytes: Int64, ping: Double?) {
        let meter = SpeedMeter(way: way, base: base)
        meter.begin()
        defer { meter.end() }
        // Hat doluyken gecikme de yoklanır.
        let probe = Task { () -> Double? in
            try? await Task.sleep(for: .seconds(warmUp))
            return try? await latency(count: 8, pause: 0.4).median
        }
        defer { probe.cancel() }
        let clock = ContinuousClock(), start = clock.now
        var marks: [(time: Double, bytes: Int64)] = [(0, 0)]
        while true {
            try await Task.sleep(for: .milliseconds(150))
            if let problem = meter.problem { throw problem }
            let t = (clock.now - start) / .seconds(1)
            marks.append((t, meter.bytes))
            // Gösterilen hız son bir saniyenin ortalamasıdır.
            let old = marks.last { $0.time <= t - 1 } ?? marks[0]
            samples.append(Self.megabits(meter.bytes - old.bytes, t - old.time))
            if t >= seconds { break }
        }
        let total = marks[marks.count - 1], from = marks.first { $0.time >= warmUp } ?? marks[0]
        meter.end()
        guard total.bytes > 0 else { throw URLError(.timedOut) }
        let busy = await probe.value
        try Task.checkCancellation()
        return (Self.megabits(total.bytes - from.bytes, total.time - from.time), total.bytes, busy)
    }

    nonisolated static func megabits(_ bytes: Int64, _ seconds: Double) -> Double { seconds > 0 ? Double(bytes) * 8 / seconds / 1_000_000 : 0 }

    /// TCP bağlantısının kurulma süresi: sunucunun işlem süresi karışmaz.
    private func latency(count: Int, pause: Double = 0.05) async throws -> (median: Double, jitter: Double) {
        let host = NWEndpoint.Host(base.host()!), port = NWEndpoint.Port(rawValue: UInt16(base.port ?? 443))!
        var times: [Double] = [], problem: Error = URLError(.timedOut)
        for _ in 0..<count {
            do { times.append(try await Self.connect(host, port)) } catch { problem = error }
            try await Task.sleep(for: .seconds(pause))
        }
        // İlk bağlantıya adın çözülme süresi karışır.
        if times.count > 1 { times.removeFirst() }
        guard !times.isEmpty else { throw problem }
        return Self.summary(times)
    }

    /// Ortanca ve art arda ölçümler arasındaki ortalama fark.
    nonisolated static func summary(_ times: [Double]) -> (median: Double, jitter: Double) {
        let s = times.sorted(), m = s.count / 2
        let steps = zip(times, times.dropFirst()).map { abs($0 - $1) }
        return (s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2, steps.isEmpty ? 0 : steps.reduce(0, +) / Double(steps.count))
    }

    private nonisolated static func connect(_ host: NWEndpoint.Host, _ port: NWEndpoint.Port) async throws -> Double {
        let c = NWConnection(host: host, port: port, using: .tcp), queue = DispatchQueue(label: "hiz-gecikme")
        defer { c.cancel() }
        let clock = ContinuousClock(), start = clock.now
        return try await withCheckedThrowingContinuation { done in
            // Yalnızca `queue` üzerinde değişir.
            nonisolated(unsafe) var isOver = false
            @Sendable func finish(_ r: Result<Double, Error>) {
                guard !isOver else { return }
                isOver = true
                done.resume(with: r)
            }
            c.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.success((clock.now - start) / .milliseconds(1)))
                case .failed(let e), .waiting(let e): finish(.failure(e))
                case .cancelled: finish(.failure(CancellationError()))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 3) { finish(.failure(URLError(.timedOut))) }
            c.start(queue: queue)
        }
    }

    // MARK: Bağlantı bilgileri

    func loadInfo() async {
        guard !isLoadingInfo else { return }
        isLoadingInfo = true
        defer { isLoadingInfo = false }
        local = await LocalNetwork.read()
        guard asksOutside else { return }
        do {
            outside = try await Self.readOutside(base)
            infoError = nil
        } catch {
            outside = nil
            infoError = "Genel IP bilgileri alınamadı."
        }
    }

    private nonisolated static func readOutside(_ base: URL) async throws -> PublicNetwork {
        async let v4 = trace("https://1.1.1.1/cdn-cgi/trace"), v6 = trace("https://[2606:4700:4700::1111]/cdn-cgi/trace")
        let (_, r) = try await DomainLookup.fetch(base.appending(path: "__down").appending(queryItems: [URLQueryItem(name: "bytes", value: "0")]), timeout: 8)
        func head(_ n: String) -> String? { r.value(forHTTPHeaderField: n).flatMap { $0.isEmpty ? nil : $0 } }
        var p = PublicNetwork()
        let four = await v4, six = await v6, seen = head("cf-meta-ip")
        p.ipv4 = four["ip"] ?? seen.flatMap { $0.contains(":") ? nil : $0 }
        p.ipv6 = six["ip"] ?? seen.flatMap { $0.contains(":") ? $0 : nil }
        p.asn = head("asn")
        p.server = head("colo")
        p.timezone = head("timezone")
        p.tls = four["tls"]
        p.place = [head("city").map { $0.removingPercentEncoding ?? $0 }, head("country").map(PublicNetwork.country)].compactMap(\.self).joined(separator: ", ")
        // Sağlayıcının adı ve ters DNS, DNS sorgusuyla bulunur.
        let asn = p.asn, ip = p.ipv4 ?? p.ipv6
        async let name = dig(asn.flatMap { $0.wholeMatch(of: /\d{1,10}/) != nil ? ["TXT", "AS\($0).asn.cymru.com"] : nil })
        async let reverse = dig(ip.map { ["-x", $0] })
        p.provider = await name.flatMap(PublicNetwork.provider)
        p.reverse = await reverse.flatMap { $0.split(separator: "\n").first.map { $0.hasSuffix(".") ? String($0.dropLast()) : String($0) } }
        return p
    }

    private nonisolated static func trace(_ url: String) async -> [String: String] {
        guard let (data, _) = try? await DomainLookup.fetch(URL(string: url)!, timeout: 4) else { return [:] }
        return PublicNetwork.trace(String(decoding: data, as: UTF8.self))
    }

    private nonisolated static func dig(_ arguments: [String]?) async -> String? {
        guard let arguments, let s = try? await DomainLookup.run("dig", ["+short", "+time=2", "+tries=1"] + arguments, timeout: 5) else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t.hasPrefix(";") ? nil : t
    }
}

/// Aynı anda birkaç bağlantıdan veri akıtır ve geçen baytları sayar.
nonisolated final class SpeedMeter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Way: Sendable { case download, upload }
    struct Refused: Error { let status: Int }

    private static let streams = 6
    /// Sunucu daha büyük istekleri geri çeviriyor.
    private static let chunk = 25_000_000

    private let way: Way
    private let base: URL
    private let lock = NSLock()
    private var total: Int64 = 0
    private var failure: Error?
    private var isOver = false
    private var failures = 0
    private var sessions: [URLSession] = []
    private let payload: Data

    init(way: Way, base: URL) {
        self.way = way
        self.base = base
        // Sıkıştırılamasın diye rastgele.
        payload = way == .upload ? Data((0..<Self.chunk / 8).flatMap { _ in withUnsafeBytes(of: UInt64.random(in: 0...UInt64.max), Array.init) }) : Data()
    }

    var bytes: Int64 { lock.withLock { total } }
    var problem: Error? { lock.withLock { failure } }

    /// Her akış ayrı oturumdadır; tek oturum hepsini aynı HTTP/2 bağlantısına sığdırırdı.
    func begin() {
        let new = (0..<Self.streams).map { _ in
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 8
            c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            return URLSession(configuration: c, delegate: self, delegateQueue: nil)
        }
        lock.withLock { sessions = new }
        new.forEach(next)
    }

    func end() {
        let old = lock.withLock {
            isOver = true
            defer { sessions = [] }
            return sessions
        }
        old.forEach { $0.invalidateAndCancel() }
    }

    private func next(_ s: URLSession) {
        // `end` ile aynı anda çalışırsa kapanmış oturumda görev açılmasın.
        lock.withLock {
            guard !isOver else { return }
            switch way {
            case .download:
                s.dataTask(with: base.appending(path: "__down").appending(queryItems: [URLQueryItem(name: "bytes", value: "\(Self.chunk)")])).resume()
            case .upload:
                var r = URLRequest(url: base.appending(path: "__up"))
                r.httpMethod = "POST"
                r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                s.uploadTask(with: r, from: payload).resume()
            }
        }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse) async -> URLSession.ResponseDisposition {
        let status = (r as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 { lock.withLock { failure = Refused(status: status) } }
        return status == 200 ? .allow : .cancel
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if way == .download { lock.withLock { total += Int64(data.count) } }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didSendBodyData sent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if way == .upload { lock.withLock { total += sent } }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            // Tek tük kopan bağlantı yeniden açılır, ısrar eden hata testi bitirir.
            let stop = lock.withLock {
                failures += 1
                if failures > Self.streams, failure == nil { failure = error }
                return isOver || failure != nil
            }
            if stop { return }
        }
        next(s)
    }
}
