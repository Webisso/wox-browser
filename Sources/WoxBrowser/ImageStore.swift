import AppKit
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Üretilen ya da üretilmekte olan bir görsel. Dosyalar aynı klasörde `file` adlarıyla durur.
nonisolated struct ImageJob: Codable, Equatable, Identifiable, Sendable {
    enum State: String, Codable, Sendable { case sending, queued, running, finished, failed, stopped }

    var id = UUID()
    var date = Date.now
    let model: String
    let prompt: String
    let options: [String: String]
    /// Gönderilen görseller.
    var inputs: [String] = []
    var outputs: [String] = []
    /// Wiro'daki kimliği; uygulama kapansa da sonuç bununla alınır.
    var task: String?
    var state = State.sending
    var error: String?
    /// Üretmeden önce gösterilen tahmin.
    var estimate: Double?
    /// Hesaptan düşen gerçek ücret.
    var cost: Double?
    var seconds: Double?

    var isActive: Bool { [.sending, .queued, .running].contains(state) }
}

/// Üretilecek görsele eklenen resim.
nonisolated struct ImageInput: Identifiable, Equatable, Sendable {
    let id = UUID()
    let file: ImageUpload
}

nonisolated enum ImageFiles {
    /// Konum gibi gizli bilgileri atar, yönünü düzeltir, çok büyükse küçültür. Görsel değilse nil.
    @concurrent static func prepare(_ data: Data) async -> ImageUpload? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = thumbnail(source, 4096) else { return nil }
        let isPNG = CGImageSourceGetType(source).map { UTType($0 as String) == .png } ?? false
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let type: UTType = isPNG || hasAlpha ? .png : .jpeg
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { return nil }
        return ImageUpload(name: type == .png ? "gorsel.png" : "gorsel.jpg", type: type == .png ? "image/png" : "image/jpeg", data: out as Data)
    }

    /// Ekranda gösterilecek boyda açar; 4K dosyalar olduğu gibi bellekte tutulmaz.
    @concurrent static func open(_ data: Data, maxPixels: Int) async -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { thumbnail($0, maxPixels) }
    }

    /// "2752 × 1536"
    static func size(_ data: Data) -> String? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(w) × \(h)"
    }

    /// İçeriğe göre uzantı; Wiro'nun verdiği ada güvenilmez.
    static func ending(_ data: Data) -> String? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), let t = CGImageSourceGetType(s).flatMap({ UTType($0 as String) }), t.conforms(to: .image) else { return nil }
        return t == .jpeg ? "jpg" : t.preferredFilenameExtension
    }

    private static func thumbnail(_ source: CGImageSource, _ size: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size,
        ] as CFDictionary)
    }
}

/// Bir profilin görselleri. Klasör verilmezse (geçici pencere) her şey yalnızca bellekte durur.
@Observable
final class ImageStore {
    /// En yeniden eskiye.
    private(set) var jobs: [ImageJob] = []
    /// Sonucu gösterilen iş.
    var selectedID: ImageJob.ID?

    // Hazırlanan istek
    var prompt = ""
    private(set) var inputs: [ImageInput] = []
    /// Eklenemeyen görsel ya da gönderilemeyen istek için uyarı.
    var warning: String?

    let account: WiroAccount
    let profile: Profile.ID?
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored private let folder: URL?
    @ObservationIgnored private var memory: [String: Data] = [:]
    @ObservationIgnored private var tasks: [ImageJob.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var isClosed = false
    /// Durum soruları arasındaki bekleme; testlerde kısalır.
    @ObservationIgnored var pause = Duration.seconds(2)

    init(folder: URL? = nil, account: WiroAccount = WiroAccount(), profile: Profile.ID? = nil, settings: AppSettings) {
        self.folder = folder
        self.account = account
        self.profile = profile
        self.settings = settings
    }

    private var list: JSONFile<[ImageJob]>? { folder.map { JSONFile(url: $0.appending(path: "liste.json")) } }

    /// Kayıtlar ilk gerektiğinde okunur; yarım kalan işlerin sonucu Wiro'dan sorulur.
    func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        jobs = list?.load() ?? []
        for job in jobs where job.isActive {
            if job.task == nil {
                change(job.id) { $0.state = .failed; $0.error = "İstek gönderilirken uygulama kapandı. Ücret alınıp alınmadığını Wiro panelinden görebilirsin." }
            } else { follow(job.id) }
        }
        if selectedID == nil { selectedID = jobs.first?.id }
    }

    /// Panel yeniden açılınca önceki sonuç gösterilmez; süren iş ve gönderilmemiş istek bırakılmaz.
    func startFresh() {
        load()
        guard let job = selected, !job.isActive else { return }
        selectedID = nil
        warning = nil
        if jobs.contains(where: { $0.prompt == prompt.trimmingCharacters(in: .whitespacesAndNewlines) }) { prompt = ""; inputs = [] }
    }

    // MARK: Model ve ayarları

    var model: ImageModel {
        get { ImageModel.named(settings.values.imageModel) }
        set { settings.values.imageModel = newValue.id }
    }

    var values: [String: String] { model.values(settings.values.imageOptions[model.id]) }

    func set(_ option: ImageModel.Option, _ value: String) {
        var v = values
        v[option.id] = value
        settings.values.imageOptions[model.id] = v
    }

    func resetOptions() { settings.values.imageOptions[model.id] = nil }
    var hasStandardOptions: Bool { values == model.values(nil) }

    /// Modelin alabildiği kadarı gönderilir.
    var sentInputs: [ImageInput] { Array(inputs.prefix(model.maxInputs)) }
    var estimate: Double? { account.price(model, for: profile).estimate(values, inputs: sentInputs.count) }
    /// Bu profilde şimdiye kadar ödenen.
    var spent: Double { jobs.compactMap(\.cost).reduce(0, +) }

    // MARK: Eklenen görseller

    func add(_ files: [Data]) async {
        warning = nil
        for data in files {
            guard inputs.count < ImageModel.nanoBanana.maxInputs else {
                warning = "En çok \(ImageModel.nanoBanana.maxInputs) görsel eklenebilir."
                return
            }
            if let f = await ImageFiles.prepare(data) { inputs.append(ImageInput(file: f)) } else { warning = "Bu dosya görsel olarak açılamadı." }
        }
    }

    func add(urls: [URL]) async { await add(urls.map { (try? Data(contentsOf: $0)) ?? Data() }) }
    func remove(_ input: ImageInput) { inputs.removeAll { $0.id == input.id }; warning = nil }
    func clearInputs() { inputs = [] }

    // MARK: Üretme

    var isSending: Bool { jobs.contains { $0.state == .sending } }
    var canGenerate: Bool { !isSending && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func generate() {
        guard canGenerate else { return }
        load()
        warning = nil
        let model = model, images = sentInputs.map(\.file)
        var job = ImageJob(model: model.id, prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines), options: values, estimate: estimate)
        do {
            for (i, f) in images.enumerated() {
                let name = "\(job.id.uuidString.lowercased())-girdi\(i + 1).\(f.type == "image/png" ? "png" : "jpg")"
                try write(f.data, name)
                job.inputs.append(name)
            }
        } catch {
            warning = "Görsel kaydedilemedi: \(error.localizedDescription)"
            job.inputs.forEach(erase)
            return
        }
        jobs.insert(job, at: 0)
        selectedID = job.id
        save()
        let id = job.id
        // Pencere kapansa da işin kimliği kaydedilir; ücreti ödenen sonuç kaybolmaz.
        tasks[id] = Task {
            do {
                await account.load(for: profile)
                guard let keys = account.keys(for: profile) else { throw WiroError(.key, "Önce Ayarlar'dan Wiro API anahtarını gir.") }
                let task = try await account.api.run(model, prompt: job.prompt, values: job.options, images: images, keys: keys)
                guard !Task.isCancelled else { return }
                self.change(id) { $0.task = task; $0.state = .queued }
                self.follow(id)
            } catch { self.fail(id, WiroError.from(error)) }
        }
    }

    /// Sonuç gelene kadar durumu sorar. Kısa bağlantı kopmaları beklemeyi bozmaz.
    private func follow(_ id: ImageJob.ID) {
        tasks[id] = Task { [weak self, account, profile, pause] in
            await account.load(for: profile)
            var problems = 0
            while !Task.isCancelled {
                guard let job = self?.job(id), let task = job.task else { return }
                do {
                    guard let keys = account.keys(for: profile) else { throw WiroError(.key, "Sonucu almak için Wiro API anahtarı gerekiyor.") }
                    let p = try await account.api.progress(task, keys: keys)
                    problems = 0
                    switch p.state {
                    case .queued: self?.change(id) { $0.state = .queued }
                    case .running: self?.change(id) { $0.state = .running }
                    case .cancelled:
                        self?.change(id) { $0.state = .stopped; $0.cost = p.charged }
                        return
                    case .failed(let why):
                        self?.change(id) { $0.state = .failed; $0.error = why; $0.cost = p.charged; $0.seconds = p.seconds }
                        return
                    case .finished:
                        var files: [Data] = []
                        for url in p.outputs { files.append(try await account.api.file(url)) }
                        guard !Task.isCancelled else { return }
                        try self?.finish(id, files, p)
                        await self?.readCost(id, task, keys)
                        return
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    let e = WiroError.from(error)
                    problems += 1
                    if e.kind == .key || problems >= 15 {
                        self?.fail(id, e)
                        return
                    }
                }
                try? await Task.sleep(for: pause)
            }
        }
    }

    private func finish(_ id: ImageJob.ID, _ files: [Data], _ p: WiroAPI.Progress) throws {
        var names: [String] = []
        for (i, data) in files.enumerated() {
            guard let ending = ImageFiles.ending(data) else { throw WiroError(.other, "Wiro'dan gelen dosya görsel değil.") }
            let name = "\(id.uuidString.lowercased())-sonuc\(i + 1).\(ending)"
            try write(data, name)
            names.append(name)
        }
        change(id) {
            $0.outputs = names
            $0.state = .finished
            $0.error = nil
            $0.cost = p.charged
            $0.seconds = p.seconds
        }
    }

    /// Ücret iş bittikten biraz sonra işlenir.
    private func readCost(_ id: ImageJob.ID, _ task: String, _ keys: WiroKeys) async {
        for _ in 0..<15 where job(id)?.cost == nil && !Task.isCancelled {
            try? await Task.sleep(for: pause)
            if let c = try? await account.api.progress(task, keys: keys).charged { change(id) { $0.cost = c } }
        }
    }

    /// Bağlantı kurulamadığı için alınamayan sonuç, işin kimliği durduğu sürece yeniden istenebilir.
    func canFetchAgain(_ job: ImageJob) -> Bool { job.state == .failed && job.task != nil && job.cost == nil }

    func fetchAgain(_ id: ImageJob.ID) {
        guard let job = job(id), canFetchAgain(job) else { return }
        change(id) { $0.state = .running; $0.error = nil }
        follow(id)
    }

    func stop(_ id: ImageJob.ID) async {
        guard let job = job(id), job.isActive, let task = job.task, let keys = account.keys(for: profile) else { return }
        // Durduğunu, durumu soran döngü görür; iş o sırada bittiyse sonucu yine gelir.
        do { try await account.api.stop(task, isQueued: job.state == .queued, keys: keys) } catch { warning = "Durdurulamadı. \(WiroError.from(error).localizedDescription)" }
    }

    private func fail(_ id: ImageJob.ID, _ e: WiroError) { change(id) { $0.state = .failed; $0.error = e.localizedDescription } }

    // MARK: Geçmiş

    func job(_ id: ImageJob.ID?) -> ImageJob? { jobs.first { $0.id == id } }
    var selected: ImageJob? { job(selectedID) }

    /// İsteği, ayarları ve görselleriyle yeniden hazırlar.
    func reuse(_ job: ImageJob) async {
        prompt = job.prompt
        settings.values.imageModel = job.model
        settings.values.imageOptions[job.model] = job.options
        inputs = []
        await add(job.inputs.compactMap(data))
    }

    /// Sonucu düzenlenecek görsel yapar.
    func edit(_ job: ImageJob, output: Int) async {
        guard job.outputs.indices.contains(output), let d = data(job.outputs[output]) else { return }
        inputs = []
        prompt = ""
        await add([d])
    }

    func delete(_ id: ImageJob.ID) {
        guard let job = job(id), !job.isActive else { return }
        tasks.removeValue(forKey: id)?.cancel()
        (job.inputs + job.outputs).forEach(erase)
        let i = jobs.firstIndex { $0.id == id } ?? 0
        jobs.remove(at: i)
        if selectedID == id { selectedID = jobs.isEmpty ? nil : jobs[min(i, jobs.count - 1)].id }
        save()
    }

    private func change(_ id: ImageJob.ID, _ edit: (inout ImageJob) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        var j = jobs[i]
        edit(&j)
        guard j != jobs[i] else { return }
        jobs[i] = j
        save()
    }

    /// Durum sormayı bırakır; silinen profilin klasörüne bir daha yazılmaz.
    func close() {
        isClosed = true
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        memory = [:]
    }

    // MARK: Dosyalar

    private func save() {
        guard !isClosed else { return }
        do { try list?.save(jobs) } catch { NSLog("Görsel listesi kaydedilemedi: \(error)") }
    }

    func data(_ name: String) -> Data? { folder.map { try? Data(contentsOf: $0.appending(path: name)) } ?? memory[name] }

    private func write(_ data: Data, _ name: String) throws {
        guard !isClosed else { return }
        guard let folder else { return memory[name] = data }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: name), options: .atomic)
    }

    private func erase(_ name: String) {
        memory[name] = nil
        if let folder { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }

    /// İndirilen dosyanın adı: isteğin ilk kelimeleri.
    static func fileName(_ job: ImageJob, _ output: String) -> String {
        let words = job.prompt.split { !$0.isLetter && !$0.isNumber }.prefix(6).joined(separator: " ")
        return "\(words.isEmpty ? "görsel" : String(words.prefix(60))).\((output as NSString).pathExtension)"
    }
}
