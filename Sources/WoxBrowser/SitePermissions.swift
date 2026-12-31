import Foundation
import Observation
import WebKit

/// Bir sitenin isteyebildiği izinler.
enum SitePermission: String, Codable, CaseIterable, CodingKeyRepresentable, Identifiable {
    case location = "konum", notifications = "bildirim", camera = "kamera", microphone = "mikrofon"
    var id: Self { self }

    var title: String {
        switch self {
        case .location: "Konum"
        case .notifications: "Bildirimler"
        case .camera: "Kamera"
        case .microphone: "Mikrofon"
        }
    }

    var symbol: String {
        switch self {
        case .location: "location.fill"
        case .notifications: "bell.fill"
        case .camera: "video.fill"
        case .microphone: "mic.fill"
        }
    }

    /// "ornek.com … istiyor" cümlesinin ortası.
    var wish: String {
        switch self {
        case .location: "konumunu bilmek"
        case .notifications: "bildirim göndermek"
        case .camera: "kameranı kullanmak"
        case .microphone: "mikrofonunu kullanmak"
        }
    }

    static func wish(_ kinds: [SitePermission]) -> String {
        Set(kinds) == [.camera, .microphone] ? "kameranı ve mikrofonunu kullanmak" : kinds.map(\.wish).joined(separator: ", ")
    }
}

/// İzin isteyen sayfanın kaynağı.
struct SiteOrigin: Equatable {
    let scheme: String
    let host: String
    /// Varsayılan kapıysa 0.
    let port: Int

    init(scheme: String, host: String, port: Int) {
        self.scheme = scheme.lowercased()
        self.host = host.lowercased()
        self.port = [80, 443].contains(port) ? 0 : port
    }

    init(_ o: WKSecurityOrigin) { self.init(scheme: o.protocol, host: o.host, port: o.port) }

    init?(_ url: URL?) {
        guard let url, let scheme = url.scheme else { return nil }
        self.init(scheme: scheme, host: url.host() ?? "", port: url.port ?? 0)
    }

    /// Kararların saklandığı ad: "ornek.com", "localhost:3000".
    var key: String { port == 0 ? host : "\(host):\(port)" }
    var isLocalFile: Bool { scheme == "file" }
    /// İzin yalnızca kimliği doğrulanmış (https ya da bu Mac'teki) sayfalara verilir.
    var canAsk: Bool { isLocalFile || (!host.isEmpty && (scheme == "https" || (scheme == "http" && SiteSecurity.isLocal(host)))) }
    /// Dosyadan açılan sayfanın sitesi yoktur; kararı yalnızca o sayfa için geçerlidir.
    var canRemember: Bool { canAsk && !host.isEmpty }
    var name: String { host.isEmpty ? "Bu sayfa" : key }
}

/// Sitenin öğrendiği konum.
nonisolated struct LocationFix: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var accuracy: Double
    var altitude: Double?
    var altitudeAccuracy: Double?
    var heading: Double?
    var speed: Double?
    var date = Date.now

    var json: [String: Any] {
        var d: [String: Any] = ["latitude": latitude, "longitude": longitude, "accuracy": accuracy, "timestamp": (date.timeIntervalSince1970 * 1000).rounded()]
        d["altitude"] = altitude; d["altitudeAccuracy"] = altitudeAccuracy; d["heading"] = heading; d["speed"] = speed
        return d
    }
}

nonisolated enum LocationUpdate: Equatable, Sendable {
    case fix(LocationFix)
    /// macOS'te WoxBrowser'ın konum izni kapalı.
    case systemDenied
    case unavailable

    /// Sayfaya giden hata (GeolocationPositionError).
    static func error(_ code: Int, _ message: String) -> [String: Any] { ["code": code, "message": message] }

    var json: [String: Any] {
        switch self {
        case .fix(let f): f.json
        case .systemDenied: Self.error(1, "macOS'te WoxBrowser'ın konum izni kapalı")
        case .unavailable: Self.error(2, "Konum bulunamadı")
        }
    }
}

/// Sitenin göstermek istediği bildirim.
nonisolated struct SiteNotice: Equatable, Sendable {
    /// macOS'teki kimliği; aynı kimlikle gelen yenisi eskisinin yerine geçer.
    let id: String
    let site: String
    var title: String
    var body = ""
    var isSilent = false
}

/// Sitelere verilen ve engellenen izinler: konum, bildirim, kamera, mikrofon.
/// Karar site başına saklanır; dosyası yoksa (geçici pencere) yalnızca bellekte durur.
@Observable
final class SitePermissions {
    enum Decision: String, Codable { case allow = "izin", block = "engel" }

    /// "ornek.com" → [konum: izin]
    var saved: [String: [SitePermission: Decision]] { didSet { if saved != oldValue { try? file?.save(saved) } } }
    @ObservationIgnored private let file: JSONFile<[String: [SitePermission: Decision]]>?

    // Testlerde değiştirilir.
    /// Konum akışı; `exact` daha isabetli (daha yavaş) konum ister.
    @ObservationIgnored var locate: (_ exact: Bool) -> AsyncStream<LocationUpdate> = { SystemLocation.shared.updates(exact: $0) }
    /// macOS'in bildirim izni; ilk seferde sistem sorar.
    @ObservationIgnored var canNotify: () async -> Bool = { await SiteNotifier.shared.authorize() }
    /// Bildirimi gösterir; gösterilemediyse false.
    @ObservationIgnored var notify: (SiteNotice, Tab) async -> Bool = { await SiteNotifier.shared.show($0, from: $1) }
    @ObservationIgnored var withdraw: (String) -> Void = { SiteNotifier.shared.remove($0) }

    init(file: JSONFile<[String: [SitePermission: Decision]]>? = nil) {
        self.file = file
        saved = file?.load() ?? [:]
    }

    func decision(_ kind: SitePermission, for site: String) -> Decision? { saved[site]?[kind] }

    /// `nil`: yeniden sorulsun.
    func set(_ decision: Decision?, _ kind: SitePermission, for site: String) {
        var list = saved[site] ?? [:]
        list[kind] = decision
        saved[site] = list.isEmpty ? nil : list
    }
}
