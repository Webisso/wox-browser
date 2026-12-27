import SwiftUI

/// Sayfanın sağında açılan hız testi ve bağlantı bilgileri.
struct SpeedPanel: View {
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        let test = manager.speed
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text("Hız Testi").font(.system(size: 13, weight: .medium)).padding(.leading, 6)
                Spacer(minLength: 4)
                IconButton("doc.on.doc", "Bütün bilgileri kopyala", enabled: test.local != nil) { SpeedReport.copy(SpeedReport.text(test)) }
                IconButton("arrow.clockwise", "Bağlantı bilgilerini yenile", enabled: !test.isLoadingInfo && !test.isRunning) { Task { await test.loadInfo() } }
                IconButton("xmark", "Paneli kapat") { browser.showsSpeed = false }
            }
            .padding(.horizontal, 8).frame(height: 40)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SpeedMeasure(test: test)
                    if test.local?.usesVPN == true {
                        Label("VPN açık: hız ve konum, VPN sunucusuna göre ölçülür.", systemImage: "lock.shield").font(.system(size: 12)).foregroundStyle(.orange)
                    }
                    ForEach(SpeedReport.sections(test)) { SpeedSection(section: $0) }
                    if let e = test.infoError { Label(e, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange) }
                    SpeedHistory(test: test)
                    Text("Ölçüm Cloudflare sunucularıyla yapılır. Hızlı bağlantılarda bir test birkaç yüz MB veri kullanabilir.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(14)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        // Panel açılınca ölçüm başlar, kapanınca durur.
        .onAppear { test.start(refreshing: true) }
        .onDisappear { test.stop() }
    }
}

private struct SpeedMeasure: View {
    let test: SpeedTest

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(SpeedReport.speed(shown)).font(.system(size: 46, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    Text("Mbps").font(.system(size: 15)).foregroundStyle(.secondary)
                }
                .animation(.snappy(duration: 0.15), value: shown)
                Graph(values: test.samples).frame(height: 44)
                    .foregroundStyle(test.phase == .upload ? Color.purple : .blue)
            }
            HStack(alignment: .top, spacing: 8) {
                box("İndirme", "arrow.down", .blue, test.download.map(SpeedReport.speed), "Mbps", isOn: test.phase == .download)
                box("Yükleme", "arrow.up", .purple, test.upload.map(SpeedReport.speed), "Mbps", isOn: test.phase == .upload)
                box("Gecikme", "timer", .green, test.ping.map { "\(Int($0.rounded()))" }, "ms", isOn: test.phase == .ping)
            }
            if case .failed(let why) = test.phase { Label(why, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange) }
            Button { if test.isRunning { test.stop() } else { test.start() } } label: {
                Text(test.isRunning ? "Durdur" : test.phase == .idle ? "Testi Başlat" : "Yeniden Test Et").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
        }
    }

    private var shown: Double { test.isRunning ? test.current : test.download ?? 0 }

    private var title: String {
        switch test.phase {
        case .idle, .failed: "Hazır"
        case .ping: "Gecikme ölçülüyor…"
        case .download: "İndirme ölçülüyor…"
        case .upload: "Yükleme ölçülüyor…"
        case .done: "İndirme hızı"
        }
    }

    private func box(_ title: String, _ symbol: String, _ color: Color, _ value: String?, _ unit: String, isOn: Bool) -> some View {
        VStack(spacing: 4) {
            Label(title, systemImage: symbol).font(.system(size: 11)).foregroundStyle(color)
            Text(value ?? "–").font(.system(size: 19, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(unit).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
        .overlay { if isOn { RoundedRectangle(cornerRadius: 10).strokeBorder(color, lineWidth: 1.5) } }
        .accessibilityElement(children: .combine)
    }

    /// Anlık hızın çizgisi.
    private struct Graph: View {
        let values: [Double]

        var body: some View {
            GeometryReader { g in
                let top = max(values.max() ?? 1, 0.1), step = g.size.width / CGFloat(max(values.count - 1, 1))
                let points = values.enumerated().map { CGPoint(x: CGFloat($0) * step, y: g.size.height * (1 - 0.94 * $1 / top)) }
                if points.count > 1 {
                    Path { p in
                        p.addLines([CGPoint(x: 0, y: g.size.height)] + points + [CGPoint(x: g.size.width, y: g.size.height)])
                    }
                    .opacity(0.15)
                    Path { p in p.addLines(points) }.stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .accessibilityHidden(true)
        }
    }
}

private struct SpeedSection: View {
    let section: SpeedReport.Section

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title).font(.system(size: 13, weight: .semibold))
            VStack(spacing: 0) {
                ForEach(section.rows) { row in
                    if row.id != section.rows.first?.id { Divider() }
                    SpeedRow(row: row)
                }
            }
            .padding(.horizontal, 10).background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
        }
    }
}

private struct SpeedRow: View {
    let row: SpeedReport.Row
    @State private var copied = false

    var body: some View {
        Button {
            SpeedReport.copy(row.value)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.2)); copied = false }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(row.title).foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 0)
                Text(copied ? "Kopyalandı" : row.value).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12)).monospacedDigit().padding(.vertical, 7).contentShape(.rect)
        }
        .buttonStyle(.plain).help("Kopyalamak için tıkla")
    }
}

private struct SpeedHistory: View {
    let test: SpeedTest

    var body: some View {
        if !test.results.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Önceki testler").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Temizle") { test.clearResults() }.buttonStyle(.link).font(.system(size: 12))
                }
                ForEach(test.results) { r in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.date.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "tr_TR"))))
                            Text([r.provider, r.usedVPN ? "VPN" : nil].compactMap(\.self).joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text("↓ \(SpeedReport.speed(r.download))").foregroundStyle(.blue)
                        Text("↑ \(SpeedReport.speed(r.upload))").foregroundStyle(.purple)
                        Text("\(Int(r.ping.rounded())) ms").foregroundStyle(.secondary)
                    }
                    .font(.system(size: 12)).monospacedDigit().padding(.vertical, 3)
                }
            }
        }
    }
}

/// Panelde gösterilen ve kopyalanan bilgiler.
enum SpeedReport {
    struct Row: Identifiable, Equatable { let title: String; let value: String; var id: String { title } }
    struct Section: Identifiable { let title: String; let rows: [Row]; var id: String { title } }

    static func speed(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(v < 10 ? 2 : v < 100 ? 1 : 0)).locale(Locale(identifier: "tr_TR")))
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Değeri olmayan satır yazılmaz.
    private static func rows(_ list: [(String, String?)]) -> [Row] {
        list.compactMap { t, v in v.flatMap { $0.isEmpty ? nil : Row(title: t, value: $0) } }
    }

    static func sections(_ t: SpeedTest) -> [Section] {
        var out: [Section] = []
        func add(_ title: String, _ list: [(String, String?)]) {
            let r = rows(list)
            if !r.isEmpty { out.append(Section(title: title, rows: r)) }
        }
        let ms = { (v: Double?) in v.map { "\($0.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "tr_TR")))) ms" } }
        if t.phase == .done {
            add("Test ayrıntıları", [
                ("Dalgalanma (jitter)", ms(t.jitter)),
                ("Hat doluyken gecikme", ms(t.busyPing)),
                ("İndirme", t.download.map { "\(speed($0 / 8)) MB/sn" }),
                ("Yükleme", t.upload.map { "\(speed($0 / 8)) MB/sn" }),
                ("Kullanılan veri", t.results.first.map { $0.bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "tr_TR"))) }),
            ])
        }
        if let p = t.outside {
            add("İnternet", [
                ("Genel IPv4", p.ipv4), ("Genel IPv6", p.ipv6 ?? "Yok"), ("Sağlayıcı", p.provider), ("AS numarası", p.asn.map { "AS\($0)" }),
                ("IP'ye göre konum", p.place), ("Saat dilimi", p.timezone), ("Ters DNS", p.reverse), ("Test sunucusu", p.server.map { "Cloudflare \($0)" }), ("Şifreleme", p.tls),
            ])
        }
        if let n = t.local {
            func list(_ i: LocalNetwork.Interface) -> [(String, String?)] {
                [("Yerel IPv4", i.ipv4.joined(separator: "\n")), ("Yerel IPv6", i.ipv6.joined(separator: "\n")), ("Alt ağ maskesi", i.mask),
                 ("Arayüz", "\(i.kind) (\(i.name))"), ("Donanım (MAC) adresi", i.mac), ("MTU", i.mtu.map(String.init))]
            }
            let real = n.usesVPN ? n.physical : n.active
            add("Yerel ağ", (real.map(list) ?? []) + [("Modem (ağ geçidi)", n.router), ("DNS sunucuları", n.dns.joined(separator: "\n")), ("Vekil sunucu", n.proxy), ("Bu Mac'in adı", n.hostName)])
            if n.usesVPN, let v = n.active { add("VPN", list(v)) }
            if let w = n.wifi {
                add("Wi-Fi", [("Ağ", w.name), ("Sinyal", "\(w.signal) dBm (\(w.quality))"), ("Gürültü", w.noise == 0 ? nil : "\(w.noise) dBm"),
                              ("Bağlantı hızı", "\(Int(w.rate)) Mbps"), ("Standart", w.standard), ("Kanal", w.channel)])
            }
        }
        return out
    }

    static func text(_ t: SpeedTest) -> String {
        var lines: [String] = []
        if t.phase == .done, let d = t.download, let u = t.upload, let p = t.ping {
            lines += ["İndirme: \(speed(d)) Mbps", "Yükleme: \(speed(u)) Mbps", "Gecikme: \(Int(p.rounded())) ms", ""]
        }
        for s in sections(t) { lines += [s.title] + s.rows.map { "\($0.title): \($0.value.replacingOccurrences(of: "\n", with: ", "))" } + [""] }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }
}
