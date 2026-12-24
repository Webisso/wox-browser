import SwiftUI

/// "WoxBrowser Hakkında" penceresi.
struct AboutView: View {
    private static let features: [(symbol: String, title: String, text: String)] = [
        ("leaf", "Hafif", "Mac'in kendi web motorunu kullanır. Bakmadığın sekmeler uyur, bellek boşalır."),
        ("person.2", "Düzenli", "İş ve özel hayat ayrı profillerde durur. Sekme grupları ve yer işareti çubuğu elinin altındadır."),
        ("hammer", "Geliştiriciye hazır", "Yerel sunucular, ekran boyutları, JSON görünümü, DNS ve alt alan adı sorgusu içindedir."),
        ("hand.raised", "Sana ait", "Hesap istemez. Geçmişin, yer işaretlerin ve ayarların bu Mac'te kalır."),
    ]

    private var version: String {
        let i = Bundle.main.infoDictionary
        return "Sürüm \(i?["CFBundleShortVersionString"] as? String ?? "?") (\(i?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 104, height: 104)
            Text("WoxBrowser").font(.system(size: 26, weight: .bold)).padding(.top, 10)
            Text(version).font(.system(size: 13)).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 4)
            Text("Mac için sade ve hızlı bir tarayıcı. Günlük gezinmeyi hafif tutar, web sitesi yapanların her gün aradığı araçları da yanında getirir.")
                .font(.system(size: 15)).lineSpacing(4).multilineTextAlignment(.center).padding(.top, 20)
            VStack(alignment: .leading, spacing: 18) {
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
            .padding(.top, 26)
            VStack(spacing: 5) {
                Text("Kimler için?").font(.system(size: 14, weight: .semibold))
                Text("Web geliştiricileri, tasarımcılar, site yönetenler ve kalabalık olmayan bir tarayıcı isteyen herkes için.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(2).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(16)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
            .padding(.top, 26)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 36).padding(.top, 40).padding(.bottom, 32)
        .frame(width: 460)
    }
}
