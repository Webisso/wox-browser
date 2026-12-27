import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Sayfanın sağında açılan görsel paneli.
struct ImagePanel: View {
    @Environment(Browser.self) private var browser
    @State private var showsHistory = false

    var body: some View {
        let store = browser.images
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                IconButton("clock.arrow.circlepath", "Önceki görseller", selected: showsHistory) { showsHistory.toggle() }
                Text("Görsel Üret").font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                IconButton("arrow.up.left.and.arrow.down.right", "Sekmede aç") {
                    browser.show(.images)
                    browser.showsImages = false
                }
                IconButton("xmark", "Paneli kapat") { browser.showsImages = false }
            }
            .padding(.horizontal, 8).frame(height: 40)
            Divider()
            KeyGate {
                if showsHistory {
                    ImageHistory { showsHistory = false }
                } else {
                    ImageResult(store: store)
                    Divider()
                    ImageComposer(store: store).padding(12)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .modifier(ImageDrop(store: store))
    }
}

/// wox://gorsel
struct ImagePage: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        let store = browser.images
        KeyGate {
            HStack(spacing: 0) {
                ScrollView { ImageComposer(store: store, isWide: true).padding(16) }.frame(width: 340)
                Divider()
                VStack(spacing: 0) {
                    ImageResult(store: store, isWide: true)
                    if !store.jobs.isEmpty {
                        Divider()
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 8) {
                                ForEach(store.jobs) { job in
                                    ImageCard(store: store, job: job).frame(width: 84, height: 84)
                                }
                            }
                            .padding(10)
                        }
                        .frame(height: 104)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .modifier(ImageDrop(store: store))
    }
}

/// Anahtar girilmemişse içeriğin yerine onu ister.
private struct KeyGate<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        let store = browser.images, account = store.account, profile = store.profile
        Group {
            if account.isLoaded(for: profile), account.keys(for: profile) == nil {
                VStack(spacing: 14) {
                    Image(systemName: "key").font(.system(size: 34)).foregroundStyle(.tint)
                    Text("Görsel üret ve düzenle").font(.system(size: 18, weight: .semibold))
                    Text("Wiro projenin API key ve secret değerlerini bir kez gir, bütün profillerde kullan.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Anahtarı Gir…") { manager.showSettings(.wiro) }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) { content }
            }
        }
        .task(id: account.keys(for: profile)?.key) {
            await account.load(for: profile)
            store.load()
            await account.loadPrices(for: profile)
        }
    }
}

// MARK: İstek

private struct ImageComposer: View {
    @Bindable var store: ImageStore
    var isWide = false
    @State private var showsOptions = false
    @FocusState private var isWriting: Bool

    var body: some View {
        let model = store.model
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Picker("Model", selection: Binding(get: { store.model.id }, set: { store.model = .named($0) })) {
                    ForEach(ImageModel.all) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().pickerStyle(.segmented)
                Text(model.note).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            inputs(model)
            TextField(store.inputs.isEmpty ? "Nasıl bir görsel istersin?" : "Görselde ne değişsin?", text: $store.prompt, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14)).lineLimit((isWide ? 5 : 2)...(isWide ? 14 : 6))
                .focused($isWriting)
                .padding(10).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            if isWide {
                options(model)
            } else {
                Button { withAnimation(.snappy(duration: 0.2)) { showsOptions.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                        Text(showsOptions ? "Ayarlar" : summary(model)).lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(showsOptions ? 180 : 0))
                    }
                    .font(.system(size: 12)).foregroundStyle(.secondary).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Model ayarları")
                if showsOptions { options(model) }
            }
            if let warning = store.warning { Label(warning, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange) }
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.estimate.map { "Tahmini \(ImagePrice.text($0))" } ?? "Fiyat bilinmiyor").font(.system(size: 13, weight: .medium)).monospacedDigit()
                    if store.spent > 0 { Text("Bu profilde toplam \(ImagePrice.text(store.spent))").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit() }
                }
                .help("Fiyatlar Wiro'nun listesinden gelir. Hesaptan düşen gerçek ücret sonucun altında yazar.")
                Spacer()
                Button { store.generate() } label: {
                    Text(store.inputs.isEmpty ? "Üret" : "Düzenle").frame(minWidth: 60)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command).help("⌘Return")
                .disabled(!store.canGenerate)
            }
        }
        .onAppear { isWriting = true }
    }

    private func summary(_ model: ImageModel) -> String {
        let v = store.values
        // İlk ikisi her zaman, ötekiler yalnızca değiştirildiyse yazar.
        return model.options.enumerated().compactMap { i, o in
            let value = v[o.id] ?? o.standard
            return i == 0 ? o.label(value) : i == 1 || value != o.standard ? "\(o.title): \(o.label(value))" : nil
        }.joined(separator: " · ")
    }

    private func options(_ model: ImageModel) -> some View {
        let v = store.values
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(model.options) { o in
                HStack {
                    Text(o.title)
                    Spacer()
                    Picker(o.title, selection: Binding(get: { v[o.id] ?? o.standard }, set: { store.set(o, $0) })) {
                        ForEach(o.choices, id: \.value) { c in Text(title(c, of: o, model)).tag(c.value) }
                    }
                    .labelsHidden().fixedSize()
                }
                .help(o.help)
            }
            HStack {
                if let size = model.outputSize(v) { Text("Çıkacak ölçü: \(size)").foregroundStyle(.secondary) }
                Spacer()
                if !store.hasStandardOptions { Button("Varsayılana Dön") { store.resetOptions() }.buttonStyle(.link) }
            }
        }
        .font(.system(size: 12))
    }

    /// Çözünürlüklerin yanında fiyatı da yazar.
    private func title(_ c: ImageModel.Option.Choice, of o: ImageModel.Option, _ model: ImageModel) -> String {
        guard o.id == "resolution" else { return c.label }
        var v = store.values
        v[o.id] = c.value
        let price = store.account.price(model, for: store.profile).estimate(v, inputs: store.sentInputs.count)
        return price.map { "\(c.label)  (\(ImagePrice.text($0)))" } ?? c.label
    }

    private func inputs(_ model: ImageModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(store.inputs.enumerated()), id: \.element.id) { i, input in
                        DataImage(data: input.file.data, maxPixels: 160, fill: true)
                            .frame(width: 56, height: 56).clipShape(.rect(cornerRadius: 8))
                            .opacity(i < model.maxInputs ? 1 : 0.35)
                            .overlay(alignment: .topTrailing) {
                                Button { store.remove(input) } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(.white, .black.opacity(0.65))
                                }
                                .buttonStyle(.plain).padding(3).help("Kaldır").accessibilityLabel("Görseli kaldır")
                            }
                    }
                    IconMenu {
                        Button("Dosya Seç…", systemImage: "folder", action: choose)
                        Button("Panodan Yapıştır", systemImage: "doc.on.clipboard", action: paste)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "photo.badge.plus").font(.system(size: 16))
                            if store.inputs.isEmpty { Text("Düzenlenecek ya da referans görsel ekle").font(.system(size: 12)) }
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, store.inputs.isEmpty ? 14 : 0)
                        .frame(minWidth: 56, minHeight: 56).contentShape(.rect)
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])) }
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("Görseli buraya sürükleyebilirsin").accessibilityLabel("Görsel ekle")
                }
            }
            if store.inputs.count > model.maxInputs {
                Text(model.maxInputs == 1 ? "\(model.name) tek görsel alır; yalnızca ilki gönderilir." : "Yalnızca ilk \(model.maxInputs) görsel gönderilir.")
                    .font(.system(size: 11)).foregroundStyle(.orange)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.begin { r in if r == .OK { Task { await store.add(urls: panel.urls) } } }
    }

    private func paste() {
        let board = NSPasteboard.general
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        Task {
            if !files.isEmpty { await store.add(urls: files) }
            else if let d = board.data(forType: .png) ?? board.data(forType: .tiff) { await store.add([d]) }
            else { store.warning = "Panoda görsel yok." }
        }
    }
}

/// Panele bırakılan dosya ve görselleri ekler.
private struct ImageDrop: ViewModifier {
    let store: ImageStore
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2)
                        .background(.tint.opacity(0.12), in: .rect(cornerRadius: 8)).padding(2).allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted) { providers in
                Task {
                    for p in providers { await store.add([await Self.data(p) ?? Data()]) }
                }
                return !providers.isEmpty
            }
    }

    private static func data(_ p: NSItemProvider) async -> Data? {
        if p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            return await withCheckedContinuation { done in
                _ = p.loadDataRepresentation(for: .image) { d, _ in done.resume(returning: d) }
            }
        }
        return await withCheckedContinuation { done in
            _ = p.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url.flatMap { $0.isFileURL ? try? Data(contentsOf: $0) : nil }) }
        }
    }
}

// MARK: Sonuç

private struct ImageResult: View {
    enum Look: String, CaseIterable { case slider = "Önce / Sonra", side = "Yan Yana", result = "Sonuç" }

    let store: ImageStore
    var isWide = false
    @Environment(Browser.self) private var browser
    @State private var look = Look.slider
    @State private var before = 0
    @State private var output = 0

    var body: some View {
        Group {
            if let job = store.selected {
                if isWide { content(job).padding(20) } else { ScrollView { content(job).padding(12) } }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "photo").font(.system(size: 30)).foregroundStyle(.tint)
                    Text("Yaz, üret, düzenle").font(.system(size: 18, weight: .semibold))
                    Text("Bir görsel eklersen üzerinde değişiklik yapar, eklemezsen sıfırdan üretir.").font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: store.selectedID) { before = 0; output = 0 }
    }

    private func content(_ job: ImageJob) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            switch job.state {
            case .finished: finished(job)
            case .failed, .stopped: failed(job)
            default: running(job)
            }
            Text(job.prompt).font(.system(size: 13)).lineLimit(isWide ? 3 : 6).textSelection(.enabled).help(job.prompt)
            Text(details(job)).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func details(_ job: ImageJob) -> String {
        let model = ImageModel.named(job.model)
        var parts = [model.name] + model.options.prefix(2).compactMap { o in job.options[o.id].map(o.label) }
        if job.outputs.indices.contains(output), let size = store.data(job.outputs[output]).flatMap(ImageFiles.size) { parts.append(size) }
        if let s = job.seconds, s > 0 { parts.append("\(Int(s.rounded())) sn") }
        if let c = job.cost { parts.append("Ücret \(ImagePrice.text(c))") }
        else if job.state != .stopped, let e = job.estimate { parts.append("Tahmini \(ImagePrice.text(e))") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func finished(_ job: ImageJob) -> some View {
        let pixels = isWide ? 2400 : 1400
        let after = job.outputs.indices.contains(output) ? job.outputs[output] : job.outputs.first ?? ""
        if !job.inputs.isEmpty {
            HStack {
                Picker("Görünüm", selection: $look) { ForEach(Look.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                if look != .result, job.inputs.count > 1 {
                    Picker("Karşılaştırılacak görsel", selection: $before) { ForEach(job.inputs.indices, id: \.self) { Text("Görsel \($0 + 1)").tag($0) } }
                        .labelsHidden().fixedSize()
                }
            }
            .controlSize(.small)
        }
        Group {
            if job.inputs.indices.contains(before), look == .slider {
                StoredPair(store: store, before: job.inputs[before], after: after, maxPixels: pixels)
            } else if job.inputs.indices.contains(before), look == .side {
                HStack(alignment: .top, spacing: 10) {
                    ForEach([("Önce", job.inputs[before]), ("Sonra", after)], id: \.0) { title, name in
                        VStack(spacing: 5) {
                            StoredImage(store: store, name: name, maxPixels: pixels).clipShape(.rect(cornerRadius: 8))
                            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                StoredImage(store: store, name: after, maxPixels: pixels).clipShape(.rect(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: isWide ? .infinity : nil)
        .contextMenu { menu(job, after) }
        if job.outputs.count > 1 {
            HStack(spacing: 6) {
                ForEach(job.outputs.indices, id: \.self) { i in
                    Button { output = i } label: {
                        StoredImage(store: store, name: job.outputs[i], maxPixels: 160, fill: true).frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 6))
                            .overlay { if i == output { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 2) } }
                    }
                    .buttonStyle(.plain).accessibilityLabel("Sonuç \(i + 1)")
                }
            }
        }
        HStack(spacing: 8) {
            Button("İndir", systemImage: "arrow.down.to.line") { download(job, after) }.buttonStyle(.borderedProminent)
            Button("Bunu Düzenle", systemImage: "wand.and.sparkles") { Task { await store.edit(job, output: output) } }.help("Bu sonucu düzenlenecek görsel yapar")
            Spacer()
            IconButton("doc.on.doc", "Görseli kopyala") { copy(after) }
            IconButton("arrow.uturn.backward", "İsteği ve ayarlarını geri getir") { Task { await store.reuse(job) } }
            IconButton("trash", "Sil") { store.delete(job.id) }
        }
    }

    @ViewBuilder private func menu(_ job: ImageJob, _ name: String) -> some View {
        Button("İndir") { download(job, name) }
        Button("Kopyala") { copy(name) }
        Button("Bunu Düzenle") { Task { await store.edit(job, output: output) } }
    }

    private func running(_ job: ImageJob) -> some View {
        ZStack {
            if let first = job.inputs.first {
                StoredImage(store: store, name: first, maxPixels: 800).blur(radius: 14).opacity(0.5)
            } else {
                Rectangle().fill(.quaternary.opacity(0.5)).aspectRatio(1.4, contentMode: .fit)
            }
            VStack(spacing: 10) {
                ProgressView()
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    Text("\(job.state == .sending ? "Gönderiliyor" : job.state == .queued ? "Sırada" : "Üretiliyor")… \(max(0, Int(t.date.timeIntervalSince(job.date)))) sn")
                        .font(.system(size: 13)).monospacedDigit()
                }
                if job.task != nil { Button("Durdur") { Task { await store.stop(job.id) } } }
            }
        }
        .clipShape(.rect(cornerRadius: 10))
        .frame(maxWidth: .infinity, maxHeight: isWide ? .infinity : nil)
    }

    private func failed(_ job: ImageJob) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if job.state == .stopped { Label("Durduruldu.", systemImage: "stop.circle").foregroundStyle(.secondary) }
            else { Label(job.error ?? "Üretilemedi.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).textSelection(.enabled) }
            HStack {
                if store.canFetchAgain(job) { Button("Sonucu Yeniden Al") { store.fetchAgain(job.id) } }
                Button("İsteği Geri Getir") { Task { await store.reuse(job) } }
                Button("Sil") { store.delete(job.id) }
            }
        }
        .font(.system(size: 13)).padding(.vertical, 8)
    }

    private func download(_ job: ImageJob, _ name: String) {
        guard let data = store.data(name) else { return }
        browser.save(data, as: ImageStore.fileName(job, name))
    }

    private func copy(_ name: String) {
        guard let image = store.data(name).flatMap(NSImage.init(data:)) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}

/// Üst üste duran iki görseli sürüklenen bir çizgiyle karşılaştırır.
struct CompareView: View {
    let before: CGImage
    let after: CGImage
    @State private var split = 0.5

    var body: some View {
        Image(decorative: after, scale: 1).resizable().aspectRatio(contentMode: .fit)
            .hidden()
            .overlay {
                GeometryReader { g in
                    let x = g.size.width * split
                    ZStack(alignment: .topLeading) {
                        layer(after, "Sonra", .topTrailing, g.size)
                            .mask(alignment: .trailing) { Rectangle().frame(width: g.size.width - x) }
                        layer(before, "Önce", .topLeading, g.size)
                            .mask(alignment: .leading) { Rectangle().frame(width: x) }
                        Rectangle().fill(.white).frame(width: 2).shadow(radius: 2)
                            .overlay {
                                Image(systemName: "arrow.left.and.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                                    .frame(width: 28, height: 28).background(.white, in: .circle).shadow(radius: 3)
                            }
                            .offset(x: x - 1)
                    }
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { split = min(1, max(0, $0.location.x / max(1, g.size.width))) })
                }
            }
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityElement().accessibilityLabel("Önce ve sonra karşılaştırması").accessibilityValue("Önce yüzde \(Int(split * 100))")
            .accessibilityAdjustableAction { split = min(1, max(0, split + ($0 == .increment ? 0.1 : -0.1))) }
    }

    /// Oranları farklıysa eski görsel aynı alana sığdırılır.
    private func layer(_ image: CGImage, _ title: String, _ corner: Alignment, _ size: CGSize) -> some View {
        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            .frame(width: size.width, height: size.height)
            .background(Checkerboard())
            .overlay(alignment: corner) {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.55), in: .capsule).padding(8)
            }
    }
}

/// Saydam yerlerin arkasındaki kareler.
private struct Checkerboard: View {
    var body: some View {
        Canvas { c, size in
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.86)))
            var dark = Path()
            for y in 0...Int(size.height / 10) {
                for x in stride(from: y % 2, through: Int(size.width / 10), by: 2) { dark.addRect(CGRect(x: x * 10, y: y * 10, width: 10, height: 10)) }
            }
            c.fill(dark, with: .color(Color(white: 0.74)))
        }
    }
}

private struct StoredPair: View {
    let store: ImageStore
    let before: String
    let after: String
    let maxPixels: Int
    @State private var images: (CGImage, CGImage)?

    var body: some View {
        ZStack {
            if let images { CompareView(before: images.0, after: images.1) }
            else { Rectangle().fill(.quaternary.opacity(0.5)).aspectRatio(1.4, contentMode: .fit).clipShape(.rect(cornerRadius: 10)) }
        }
        .task(id: before + after) {
            guard let b = store.data(before), let a = store.data(after),
                  let x = await ImageFiles.open(b, maxPixels: maxPixels), let y = await ImageFiles.open(a, maxPixels: maxPixels) else { return }
            images = (x, y)
        }
    }
}

private struct StoredImage: View {
    let store: ImageStore
    let name: String
    let maxPixels: Int
    var fill = false

    var body: some View { DataImage(data: store.data(name), maxPixels: maxPixels, fill: fill).id(name) }
}

/// Görseli gösterileceği boyda arka planda açar.
private struct DataImage: View {
    let data: Data?
    let maxPixels: Int
    var fill = false
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                if fill { Color.clear.overlay { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) } }
                else { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit).background(Checkerboard()) }
            } else if fill {
                Rectangle().fill(.quaternary.opacity(0.5))
            } else {
                Rectangle().fill(.quaternary.opacity(0.5)).aspectRatio(1.4, contentMode: .fit)
            }
        }
        .task { if image == nil, let data { image = await ImageFiles.open(data, maxPixels: maxPixels) } }
    }
}

// MARK: Geçmiş

private struct ImageHistory: View {
    let opened: () -> Void
    @Environment(Browser.self) private var browser

    var body: some View {
        let store = browser.images
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                ForEach(store.jobs) { ImageCard(store: store, job: $0, opened: opened).aspectRatio(1, contentMode: .fit) }
            }
            .padding(12)
        }
        .overlay {
            if store.jobs.isEmpty {
                Text(browser.isTemporary ? "Geçici pencerede görseller saklanmaz." : "Henüz görsel yok.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
            }
        }
    }
}

private struct ImageCard: View {
    let store: ImageStore
    let job: ImageJob
    var opened: () -> Void = {}

    var body: some View {
        Button {
            store.selectedID = job.id
            opened()
        } label: {
            ZStack {
                if let name = job.outputs.first { StoredImage(store: store, name: name, maxPixels: 320, fill: true) }
                else {
                    Rectangle().fill(.quaternary.opacity(0.6))
                    if job.isActive { ProgressView().controlSize(.small) }
                    else { Image(systemName: job.state == .stopped ? "stop.circle" : "exclamationmark.triangle").foregroundStyle(.secondary) }
                }
            }
            .clipShape(.rect(cornerRadius: 8)).contentShape(.rect)
            .overlay { if store.selectedID == job.id { RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2) } }
        }
        .buttonStyle(.plain).help(job.prompt).accessibilityLabel(job.prompt)
        .contextMenu { Button("Sil", role: .destructive) { store.delete(job.id) }.disabled(job.isActive) }
    }
}
