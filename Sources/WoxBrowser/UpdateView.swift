import SwiftUI

/// Açılışta yeni sürüm bulununca pencerenin üstünde sorulan soru.
struct UpdatePrompt: View {
    let updater: Updater
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 18) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 68, height: 68)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Yeni sürüm hazır").font(.system(size: 21, weight: .bold))
                    Text("WoxBrowser \(updater.release?.version.description ?? "") çıktı, sendeki sürüm \(updater.current.description).")
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }
            }
            if let notes = updater.release?.notes, !notes.isEmpty { ReleaseNotes(text: notes) }
            switch updater.phase {
            case .downloading, .installing, .installed:
                HStack { UpdateProgress(updater: updater); if case .downloading = updater.phase { Button("İptal") { updater.cancel() } } }
            default:
                if case .failed(let message) = updater.phase { UpdateFailure(message: message, page: updater.release?.page) }
                HStack(spacing: 10) {
                    Button("Bu Sürümü Atla") { updater.skip(); close() }
                    Spacer()
                    Button("Sonra Güncelle", action: close).keyboardShortcut(.cancelAction)
                    Button("Şimdi Güncelle") { updater.install() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .controlSize(.large)
        .padding(28)
        .frame(width: 520)
    }
}

/// Hakkında penceresindeki güncelleme satırı.
struct UpdateRow: View {
    let updater: Updater

    var body: some View {
        VStack(spacing: 10) {
            switch updater.phase {
            case .idle: check("Güncellemeleri Denetle")
            case .checking: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Denetleniyor…").foregroundStyle(.secondary) }
            case .upToDate:
                Label("En yeni sürümü kullanıyorsun", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                check("Yeniden Denetle")
            case .available:
                Text("Sürüm \(updater.release?.version.description ?? "") hazır").font(.system(size: 14, weight: .semibold))
                HStack {
                    Button("Şimdi Güncelle") { updater.install() }.buttonStyle(.borderedProminent)
                    if let page = updater.release?.page { Button("Neler Değişti?") { NSWorkspace.shared.open(page) } }
                }
            case .downloading, .installing, .installed: UpdateProgress(updater: updater).frame(maxWidth: 300)
            case .failed(let message):
                UpdateFailure(message: message, page: updater.release?.page ?? Updater.repository.appending(path: "releases"))
                check("Yeniden Dene")
            }
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity)
    }

    private func check(_ title: String) -> some View { Button(title) { Task { await updater.check() } } }
}

private struct UpdateProgress: View {
    let updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if case .downloading(let part) = updater.phase {
                ProgressView(value: min(max(part, 0), 1))
                Text("İndiriliyor… %\(Int(part * 100))").foregroundStyle(.secondary).monospacedDigit()
            } else {
                ProgressView().progressViewStyle(.linear)
                Text(updater.phase == .installed ? "Yeniden başlatılıyor…" : "Kuruluyor…").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13))
    }
}

private struct UpdateFailure: View {
    let message: String
    let page: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            if let page { Button("İndirme Sayfasını Aç") { NSWorkspace.shared.open(page) }.buttonStyle(.link) }
        }
        .font(.system(size: 13))
    }
}

/// Sürüm notları: başlıklar, maddeler ve düz yazı.
struct ReleaseNotes: View {
    let text: String

    enum Line: Equatable { case title(String), item(String), text(String) }

    /// Kurulum bölümü yalnızca indirme sayfası içindir; uygulamada gösterilmez.
    static func lines(_ text: String) -> [Line] {
        let own = text.replacing("\r", with: "").components(separatedBy: "<!-- kurulum -->")[0]
        return own.components(separatedBy: "\n").compactMap { raw in
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("<") || l.hasPrefix("![") { return nil }
            if l.hasPrefix("#") { return .title(l.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)) }
            if l.hasPrefix("- ") || l.hasPrefix("* ") { return .item(String(l.dropFirst(2))) }
            return .text(l)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(Self.lines(text).enumerated()), id: \.offset) { _, line in
                    switch line {
                    case .title(let t): Text(rich(t)).font(.system(size: 14, weight: .semibold)).padding(.top, 4)
                    case .item(let t): HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•").foregroundStyle(.orange); Text(rich(t)) }
                    case .text(let t): Text(rich(t))
                    }
                }
            }
            .font(.system(size: 13)).lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(height: 210)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
    }

    private func rich(_ s: String) -> AttributedString { (try? AttributedString(markdown: s)) ?? AttributedString(s) }
}
