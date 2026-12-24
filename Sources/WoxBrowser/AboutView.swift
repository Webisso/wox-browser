import SwiftUI

/// "WoxBrowser Hakkında" penceresi.
struct AboutView: View {
    let updater: Updater

    private static let features: [(symbol: String, title: String, text: String)] = [
        ("leaf", "Hafif", "Mac'in kendi web motorunu kullanır. Bakmadığın sekmeler uyur, bellek boşalır."),
        ("person.2", "Düzenli", "İş ve özel hayat ayrı profillerde durur. Sekme grupları ve yer işareti çubuğu elinin altındadır."),
        ("hammer", "Geliştiriciye hazır", "Yerel sunucular, ekran boyutları, JSON görünümü, DNS ve alt alan adı sorgusu içindedir."),
        ("hand.raised", "Sana ait", "Hesap istemez. Geçmişin, yer işaretlerin ve ayarların bu Mac'te kalır."),
    ]

    private var version: String {
        "Sürüm \(updater.current.description)"
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 84, height: 84)
            Text("WoxBrowser").font(.system(size: 26, weight: .bold)).padding(.top, 10)
            Text(version).font(.system(size: 13)).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 4)
            UpdateRow(updater: updater).frame(minHeight: 58).padding(.top, 14)
            Text("Mac için sade ve hızlı bir tarayıcı. Günlük gezinmeyi hafif tutar, web sitesi yapanların her gün aradığı araçları da yanında getirir.")
                .font(.system(size: 15)).lineSpacing(4).multilineTextAlignment(.center).padding(.top, 16)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Self.features, id: \.title) { f in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: f.symbol).font(.system(size: 17)).foregroundStyle(.orange).frame(width: 26, height: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.title).font(.system(size: 14, weight: .semibold))
                            Text(f.text).font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(2)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 20)
            VStack(spacing: 5) {
                Text("Kimler için?").font(.system(size: 14, weight: .semibold))
                Text("Web geliştiricileri, tasarımcılar, site yönetenler ve kalabalık olmayan bir tarayıcı isteyen herkes için.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(2).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
            .padding(.top, 20)
            Button("GitHub'da Aç") { NSWorkspace.shared.open(Updater.repository) }.buttonStyle(.link).font(.system(size: 13)).padding(.top, 14)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 36).padding(.top, 32).padding(.bottom, 22)
        .frame(width: 460)
    }
}
