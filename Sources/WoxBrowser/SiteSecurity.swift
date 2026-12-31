import CryptoKit
import Security
import SwiftUI

/// Açık sayfanın bağlantı güvenliği.
enum SiteSecurity {
    /// Yerel ya da henüz yüklenmemiş site; `hidden` ise web sitesi değildir.
    case hidden, neutral, secure, mixed, insecure, badCertificate

    /// `committed`: gerçekten yüklenmiş sayfa. Adres değişip sayfa henüz gelmemişse eski sitenin kilidi gösterilmez.
    static func of(_ url: URL?, committed: URL?, hasCertificate: Bool, onlySecureContent: Bool) -> SiteSecurity {
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return .hidden }
        guard let committed, committed.scheme?.lowercased() == scheme, committed.host() == url.host(), committed.port == url.port else { return .neutral }
        if scheme == "http" { return isLocal(url.host()) ? .neutral : .insecure }
        guard hasCertificate else { return .neutral }
        return onlySecureContent ? .secure : .mixed
    }

    static func isLocal(_ host: String?) -> Bool {
        guard let host = host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
        return host == "localhost" || host == "::1" || host == "0.0.0.0" || (host.hasPrefix("127.") && host.allSatisfy { $0.isNumber || $0 == "." })
            || [".localhost", ".local", ".test"].contains(where: host.hasSuffix)
    }

    var symbol: String {
        switch self {
        case .hidden, .neutral: "info.circle"
        case .secure: "lock.fill"
        case .mixed: "lock.trianglebadge.exclamationmark.fill"
        case .insecure: "lock.open.fill"
        case .badCertificate: "lock.slash.fill"
        }
    }

    var color: Color {
        switch self {
        case .hidden, .neutral: .secondary
        case .secure: .green
        case .mixed: .orange
        case .insecure: .orange
        case .badCertificate: .red
        }
    }

    var title: String {
        switch self {
        case .hidden, .neutral: "Site bilgileri"
        case .secure: "Bağlantı güvenli"
        case .mixed: "Bağlantı kısmen güvenli"
        case .insecure: "Bağlantı güvenli değil"
        case .badCertificate: "Sertifika geçersiz"
        }
    }

    var text: String {
        switch self {
        case .hidden, .neutral: "Bu bir yerel adres ya da sayfa henüz yüklenmedi."
        case .secure: "Bu siteye gönderdiğin bilgiler (şifre, kart numarası gibi) şifrelenir, yolda okunamaz."
        case .mixed: "Sayfa şifreli ama içindeki bazı resim veya dosyalar şifresiz geliyor."
        case .insecure: "Bu siteye yazdıkların şifrelenmeden gider, başkaları görebilir. Şifre veya kart bilgisi girme."
        case .badCertificate: "Site kimliğini kanıtlayamadı. Başka biri bu sitenin yerine geçmeye çalışıyor olabilir."
        }
    }
}

/// Bir sertifikanın okunabilir bilgileri.
struct Certificate: Identifiable {
    let id: Int
    let name: String
    let organization: String?
    let issuer: String
    let issuerOrganization: String?
    let notBefore: Date?
    let notAfter: Date?
    let hosts: [String]
    let key: String
    let serial: String
    let fingerprint: String

    static func chain(_ trust: SecTrust?) -> [Certificate] {
        chain((trust.flatMap(SecTrustCopyCertificateChain) as? [SecCertificate]) ?? [])
    }

    static func chain(_ list: [SecCertificate]) -> [Certificate] { list.enumerated().map { Certificate($1, id: $0) } }

    init(_ c: SecCertificate, id: Int) {
        self.id = id
        let values = SecCertificateCopyValues(c, nil, nil) as? [CFString: [CFString: Any]] ?? [:]
        func parts(_ oid: CFString) -> [[CFString: Any]] { values[oid]?[kSecPropertyKeyValue] as? [[CFString: Any]] ?? [] }
        func part(_ list: [[CFString: Any]], _ label: String) -> String? {
            let v = list.first { $0[kSecPropertyKeyLabel] as? String == label }?[kSecPropertyKeyValue]
            return v as? String ?? (v as? [String])?.first
        }
        func date(_ oid: CFString) -> Date? {
            (values[oid]?[kSecPropertyKeyValue] as? NSNumber).map { Date(timeIntervalSinceReferenceDate: $0.doubleValue) }
        }
        let subject = parts(kSecOIDX509V1SubjectName), from = parts(kSecOIDX509V1IssuerName)
        let commonName = "2.5.4.3", organizationName = "2.5.4.10"
        organization = part(subject, organizationName)
        name = SecCertificateCopySubjectSummary(c) as String? ?? organization ?? "Bilinmiyor"
        issuerOrganization = part(from, organizationName)
        issuer = part(from, commonName) ?? issuerOrganization ?? "Bilinmiyor"
        notBefore = date(kSecOIDX509V1ValidityNotBefore)
        notAfter = date(kSecOIDX509V1ValidityNotAfter)
        hosts = parts(kSecOIDSubjectAltName).compactMap {
            ["DNS Name", "IP Address"].contains($0[kSecPropertyKeyLabel] as? String) ? $0[kSecPropertyKeyValue] as? String : nil
        }
        let attributes = SecCertificateCopyKey(c).flatMap(SecKeyCopyAttributes) as? [CFString: Any] ?? [:]
        let type = attributes[kSecAttrKeyType] as? String
        let size = (attributes[kSecAttrKeySizeInBits] as? NSNumber).map { " \($0) bit" } ?? ""
        key = type == nil ? "Bilinmiyor" : (type == kSecAttrKeyTypeRSA as String ? "RSA" : "Eliptik eğri (EC)") + size
        serial = Self.hex((SecCertificateCopySerialNumberData(c, nil) as Data?) ?? Data())
        fingerprint = Self.hex(Data(SHA256.hash(data: SecCertificateCopyData(c) as Data)))
    }

    private static func hex(_ d: Data) -> String { d.map { String(format: "%02X", $0) }.joined(separator: ":") }
}

/// Tarihleri "24 Aralık 2026" biçiminde, kalan süreyle yazar.
enum DateText {
    static func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "tr"))) }

    static func remaining(_ d: Date, now: Date = .now) -> String {
        let days = Int((d.timeIntervalSince(now) / 86400).rounded(.down))
        return days < 0 ? "süresi doldu" : days == 0 ? "bugün bitiyor" : "\(days) gün kaldı"
    }
}

/// Adresin solundaki kilit.
struct SecurityButton: View {
    let browser: Browser

    var body: some View {
        let s = browser.active.security
        if s != .hidden {
            Button { browser.showsSiteInfo.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: s.symbol).font(.system(size: 12, weight: .semibold))
                    if s == .insecure || s == .badCertificate { Text("Güvenli değil").font(.system(size: 11, weight: .medium)) }
                }
                .foregroundStyle(s.color)
                .padding(.horizontal, 6).frame(minWidth: 26, minHeight: 22).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("\(s.title)\nSertifika ve site bilgileri için tıkla")
            .accessibilityLabel(s.title)
            .popover(isPresented: Bindable(browser).showsSiteInfo, arrowEdge: .bottom) { SiteInfo(browser: browser) }
        }
    }
}

struct SiteInfo: View {
    let browser: Browser
    @State private var chosen = 0
    /// Baştan hazır olmalı; sonradan gelirse pencere küçük kalıyor.
    @State private var chain: [Certificate]

    init(browser: Browser) {
        self.browser = browser
        _chain = State(initialValue: browser.active.certificates)
    }

    var body: some View {
        let tab = browser.active, s = tab.security
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: s.symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(s.color)
                    .frame(width: 44, height: 44).background(s.color.opacity(0.15), in: .circle)
                VStack(alignment: .leading, spacing: 5) {
                    Text(tab.url?.host(percentEncoded: false) ?? "").font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(s.title).font(.system(size: 13, weight: .medium)).foregroundStyle(s.color)
                    Text(s.text).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            if tab.failure == nil, let origin = SiteOrigin(tab.url), origin.canRemember {
                Divider()
                SitePermissionRows(browser: browser, site: origin.key).padding(.horizontal, 20).padding(.vertical, 14)
            }
            if !chain.isEmpty { certificate }
            if let host = tab.url?.host(), !SiteSecurity.isLocal(host) {
                Divider()
                LazyVGrid(columns: [GridItem(spacing: 10), GridItem()], spacing: 10) {
                    ForEach(DomainLookup.Section.allCases) { section in
                        Button { browser.showsSiteInfo = false; browser.lookUp(host, section) } label: {
                            Label(section.title, systemImage: section.symbol).frame(maxWidth: .infinity)
                        }
                    }
                }
                .controlSize(.large).padding(16)
            }
        }
        .frame(width: 440)
    }

    @ViewBuilder private var certificate: some View {
        let c = chain[min(chosen, chain.count - 1)]
        Divider()
        VStack(alignment: .leading, spacing: 14) {
            if chain.count > 1 {
                Picker("Sertifika", selection: $chosen) {
                    ForEach(chain) { Text($0.id == 0 ? "\($0.name) (site)" : $0.id == chain.count - 1 ? "\($0.name) (kök)" : "\($0.name) (ara)").tag($0.id) }
                }
                .font(.system(size: 13, weight: .semibold))
            } else {
                Text("Sertifika").font(.system(size: 13, weight: .semibold))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    InfoRow("Kime verildi", [c.name, c.organization].compactMap(\.self).joined(separator: "\n"))
                    InfoRow("Kim verdi", [c.issuer, c.issuerOrganization == c.issuer ? nil : c.issuerOrganization].compactMap(\.self).joined(separator: "\n"))
                    if let d = c.notBefore { InfoRow("Başlangıç", DateText.day(d)) }
                    if let d = c.notAfter {
                        InfoRow("Bitiş", "\(DateText.day(d)) (\(DateText.remaining(d)))", color: d < .now ? .red : d.timeIntervalSinceNow < 14 * 86400 ? .orange : nil)
                    }
                    if !c.hosts.isEmpty { InfoRow("Geçerli adresler", c.hosts.prefix(30).joined(separator: "\n") + (c.hosts.count > 30 ? "\n… ve \(c.hosts.count - 30) adres daha" : "")) }
                    InfoRow("Anahtar", c.key)
                    InfoRow("Seri no", c.serial, code: true)
                    InfoRow("SHA-256 izi", c.fingerprint, code: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 260)
        }
        .padding(20)
    }
}

/// Solda ad, sağda seçilebilir değer.
struct InfoRow: View {
    let label: String
    let value: String
    var code = false
    var color: Color?

    init(_ label: String, _ value: String, code: Bool = false, color: Color? = nil) {
        self.label = label; self.value = value; self.code = code; self.color = color
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
            Text(value).font(.system(size: code ? 12 : 13, design: code ? .monospaced : .default))
                .foregroundStyle(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
    }
}
