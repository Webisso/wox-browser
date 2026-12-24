import Network
import SwiftUI

/// Bir sayfanın neden açılamadığı ve bunun kullanıcıya nasıl anlatılacağı.
enum PageProblem: Equatable {
    case offline, notFound, refused, timeout, connectionLost, redirectLoop, certificate, secureConnection
    case blockedPort, fileMissing, crashed, http(Int), other

    /// Tarayıcıların web için açmadığı portlar (Fetch standardındaki liste).
    private static let blockedPorts: Set<Int> = [
        1, 7, 9, 11, 13, 15, 17, 19, 20, 21, 22, 23, 25, 37, 42, 43, 53, 69, 77, 79, 87, 95, 101, 102, 103, 104, 109, 110, 111, 113,
        115, 117, 119, 123, 135, 137, 139, 143, 161, 179, 389, 427, 465, 512, 513, 514, 515, 526, 530, 531, 532, 540, 548, 554, 556,
        563, 587, 601, 636, 989, 990, 993, 995, 1719, 1720, 1723, 2049, 3659, 4045, 5060, 5061, 6000, 6566, 6665, 6666, 6667, 6668,
        6669, 6697, 10080,
    ]
    static func isBlockedPort(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased()) && url.port.map(blockedPorts.contains) == true
    }

    init(_ error: NSError) {
        if error.domain == "WebKitErrorDomain", error.code == 103 { self = .blockedPort; return }
        guard error.domain == NSURLErrorDomain else { self = .other; return }
        self = switch error.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff: .offline
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: .notFound
        case NSURLErrorCannotConnectToHost: .refused
        case NSURLErrorTimedOut: .timeout
        case NSURLErrorNetworkConnectionLost: .connectionLost
        case NSURLErrorHTTPTooManyRedirects: .redirectLoop
        case NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid: .certificate
        case NSURLErrorSecureConnectionFailed: .secureConnection
        case NSURLErrorFileDoesNotExist, NSURLErrorNoPermissionsToReadFile: .fileMissing
        default: .other
        }
    }

    struct Look {
        let symbol: String
        let color: Color
        let title: String
        let text: String
        var tips: [String] = []
    }

    func look(for url: URL?) -> Look {
        let host = url?.host(percentEncoded: false) ?? "Bu site"
        let isLocal = SiteSecurity.isLocal(url?.host())
        switch self {
        case .offline:
            return Look(symbol: "wifi.slash", color: .gray, title: "İnternet bağlantın yok",
                        text: "Bağlantı geri gelince sayfa kendiliğinden açılacak.",
                        tips: ["Wi-Fi'nin açık olduğuna bak", "Modemi veya ağ kablosunu kontrol et", "VPN açıksa kapatıp dene"])
        case .notFound:
            return Look(symbol: "questionmark.circle", color: .indigo, title: "Böyle bir site bulunamadı",
                        text: "\(host) adresinin yeri bulunamıyor. Yazım hatası olabilir ya da site artık yok.",
                        tips: ["Adresi harf harf kontrol et", "Alan adı yeni alındıysa yayılması biraz sürebilir", "Başka siteler de açılmıyorsa DNS ayarına bak"])
        case .refused where isLocal:
            return Look(symbol: "server.rack", color: .orange, title: "Yerel sunucu çalışmıyor",
                        text: "\(host)\(url?.port.map { ":\($0)" } ?? "") adresinde cevap veren bir program yok.",
                        tips: ["Projeni başlattığından emin ol (npm run dev gibi)", "Port numarasını kontrol et", "⌘K ile çalışan yerel sunucuları görebilirsin"])
        case .refused:
            return Look(symbol: "hand.raised", color: .orange, title: "Site bağlantıyı kabul etmedi",
                        text: "\(host) bulundu ama bağlantı kurulamadı.",
                        tips: ["Site geçici olarak kapalı olabilir, birazdan dene", "Güvenlik duvarı veya VPN engelliyor olabilir"])
        case .timeout:
            return Look(symbol: "hourglass", color: .orange, title: "Site çok geç kaldı",
                        text: "\(host) uzun süre cevap vermedi.",
                        tips: ["Site yoğun olabilir, birazdan dene", "Başka siteler de yavaşsa bağlantını kontrol et"])
        case .connectionLost:
            return Look(symbol: "bolt.horizontal.circle", color: .orange, title: "Bağlantı yarıda koptu",
                        text: "\(host) ile konuşurken bağlantı kesildi.", tips: ["Çoğu zaman yeniden denemek yeter"])
        case .redirectLoop:
            return Look(symbol: "arrow.triangle.2.circlepath", color: .purple, title: "Site kendi içinde dönüp duruyor",
                        text: "\(host) seni sürekli başka bir adrese gönderiyor ve bir sayfada durmuyor.",
                        tips: ["Bu sitenin çerezlerini silmek genelde çözer", "Site senin ise http → https yönlendirmesini kontrol et"])
        case .certificate:
            return Look(symbol: "lock.trianglebadge.exclamationmark", color: .red, title: "Bu bağlantı güvenli değil",
                        text: "\(host) kimliğini kanıtlayamadı: güvenlik sertifikası geçersiz. Seni korumak için sayfayı açmadım.",
                        tips: ["Şifre veya kart bilgisi girme", "Mac'inin tarih ve saati doğru mu, bak", "Ortak bir Wi-Fi'deysen başka ağdan dene"])
        case .secureConnection:
            return Look(symbol: "lock.slash", color: .red, title: "Güvenli bağlantı kurulamadı",
                        text: "\(host) ile şifreli bağlantıda anlaşılamadı.",
                        tips: isLocal ? ["Yerel sunucun büyük olasılıkla https değil http kullanıyor"] : ["Sitenin güvenlik ayarı eski ya da bozuk olabilir", "Birazdan yeniden dene"])
        case .blockedPort:
            return Look(symbol: "nosign", color: .red, title: "Bu port kapalı tutuluyor",
                        text: "\(url?.port.map { "\($0) portu" } ?? "Bu port") web için kullanılmaz; WebKit güvenlik için açmıyor.",
                        tips: isLocal ? ["Projeni 3000 veya 8080 gibi başka bir portta başlat"] : ["Adresteki port numarasını kontrol et"])
        case .fileMissing:
            return Look(symbol: "doc.questionmark", color: .indigo, title: "Dosya bulunamadı",
                        text: "\(url?.lastPathComponent ?? "Dosya") taşınmış, silinmiş ya da okunamıyor olabilir.")
        case .crashed:
            return Look(symbol: "exclamationmark.triangle", color: .purple, title: "Sayfa beklenmedik şekilde kapandı",
                        text: "Sayfa çok bellek kullanmış ya da bir hataya takılmış olabilir. Diğer sekmelerin etkilenmedi.")
        case .http(let code):
            return code >= 500
                ? Look(symbol: "wrench.and.screwdriver", color: .orange, title: "Sitede bir sorun var",
                       text: "\(host) bu sayfayı hazırlarken hata verdi. Sorun sende değil, sitede.", tips: ["Birkaç dakika sonra yeniden dene"])
                : code == 401 || code == 403
                ? Look(symbol: "hand.raised", color: .red, title: "Bu sayfaya girme iznin yok",
                       text: "\(host) bu sayfayı görmene izin vermedi.", tips: ["Siteye giriş yapman gerekiyor olabilir"])
                : code == 404 || code == 410
                ? Look(symbol: "magnifyingglass", color: .indigo, title: "Sayfa bulunamadı",
                       text: "\(host) açık ama bu adreste bir sayfa yok.", tips: ["Adresi kontrol et", "Sitenin ana sayfasından aramayı dene"])
                : Look(symbol: "exclamationmark.bubble", color: .orange, title: "Site isteği kabul etmedi", text: "\(host) boş bir hata cevabı gönderdi.")
        case .other:
            return Look(symbol: "exclamationmark.triangle", color: .orange, title: "Sayfa açılamadı", text: "\(host) açılırken bir sorun çıktı.")
        }
    }
}

struct ErrorPage: View {
    let tab: Tab
    let failure: Tab.Failure
    let browser: Browser

    var body: some View {
        let look = failure.problem.look(for: failure.url)
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 0) {
                    ErrorArt(symbol: look.symbol, color: look.color).padding(.bottom, 24)
                    Text(look.title).font(.system(size: 30, weight: .bold)).multilineTextAlignment(.center)
                    Text(look.text).font(.system(size: 16)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .lineSpacing(3).padding(.top, 12).frame(maxWidth: 480)
                    HStack(spacing: 12) {
                        Button { tab.reload() } label: { Label("Yeniden Dene", systemImage: "arrow.clockwise").padding(.horizontal, 8) }
                            .buttonStyle(.borderedProminent).tint(look.color == .gray ? .accentColor : look.color)
                        if tab.canGoBack { Button("Geri Dön") { tab.goBack() } }
                        extra
                    }
                    .controlSize(.extraLarge).padding(.top, 28)
                    if !look.tips.isEmpty { tips(look) }
                    Text(failure.code).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                        .textSelection(.enabled).padding(.top, 20)
                }
                .padding(.horizontal, 40).padding(.vertical, 28)
                .frame(maxWidth: .infinity, minHeight: g.size.height)
            }
        }
        .background {
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                RadialGradient(colors: [look.color.opacity(0.13), .clear], center: .init(x: 0.5, y: 0.25), startRadius: 0, endRadius: 460)
            }
        }
        .task(id: failure.url) { if failure.problem == .offline { await reloadWhenOnline() } }
    }

    @ViewBuilder private var extra: some View {
        if failure.problem == .certificate {
            Button("Sertifikayı İncele") { browser.showsSiteInfo = true }
        } else if [.notFound, .refused, .timeout, .redirectLoop].contains(failure.problem),
                  let host = failure.url?.host(), !SiteSecurity.isLocal(host) {
            Button("Alan Adını Sorgula") { browser.lookUp(host, failure.problem == .redirectLoop ? .redirects : .dns) }
        }
    }

    private func tips(_ look: PageProblem.Look) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Şunları deneyebilirsin").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(look.tips, id: \.self) { tip in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Circle().fill(look.color).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                    Text(tip).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(22)
        .frame(maxWidth: 480, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 16))
        .padding(.top, 28)
    }

    /// Bağlantı koptuğu görülüp geri gelince sayfayı yeniler.
    private func reloadWhenOnline() async {
        var wasOffline = false
        for await path in NWPathMonitor() {
            if path.status != .satisfied { wasOffline = true } else if wasOffline { return tab.reload() }
        }
    }
}

/// Küçük tarayıcı penceresi çizimi.
private struct ErrorArt: View {
    let symbol: String
    let color: Color

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(color.opacity(0.45)).frame(width: 7, height: 7) }
                Capsule().fill(color.opacity(0.18)).frame(height: 9).padding(.leading, 6)
            }
            .padding(.horizontal, 14).frame(height: 30)
            Rectangle().fill(color.opacity(0.25)).frame(height: 1.5)
            Image(systemName: symbol).font(.system(size: 52, weight: .semibold)).foregroundStyle(color.gradient)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 210, height: 146)
        .background(color.opacity(0.08), in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(color.opacity(0.35), lineWidth: 1.5) }
        .accessibilityHidden(true)
    }
}
