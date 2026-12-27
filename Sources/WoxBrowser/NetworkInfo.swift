import CoreWLAN
import Darwin
import Foundation
import SystemConfiguration

/// Bu Mac'in bağlantı bilgileri. Hepsi macOS'tan okunur, ağa istek gitmez.
nonisolated struct LocalNetwork: Equatable, Sendable {
    struct Interface: Equatable, Sendable {
        let name: String
        var kind = ""
        var ipv4: [String] = []
        var ipv6: [String] = []
        var mask: String?
        var mac: String?
        var mtu: Int?
    }
    struct WiFi: Equatable, Sendable {
        var name: String?
        let signal: Int
        let noise: Int
        let rate: Double
        let standard: String
        let channel: String

        var quality: String {
            switch signal { case (-55)...: "çok iyi"; case (-67)...: "iyi"; case (-75)...: "orta"; default: "zayıf" }
        }
    }

    var hostName = ""
    /// Trafiğin çıktığı arayüz; VPN açıksa tünel.
    var active: Interface?
    /// VPN açıkken altındaki gerçek bağlantı.
    var physical: Interface?
    var router: String?
    var dns: [String] = []
    var proxy: String?
    var wifi: WiFi?

    var usesVPN: Bool { active.map { Self.isTunnel($0.name) } ?? false }
    static func isTunnel(_ name: String) -> Bool { ["utun", "ipsec", "ppp", "tun", "tap", "wg"].contains { name.hasPrefix($0) } }

    @concurrent static func read() async -> LocalNetwork {
        var n = LocalNetwork()
        let store = SCDynamicStoreCreate(nil, "WoxBrowser" as CFString, nil, nil)
        func value(_ key: String) -> [String: Any] { SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] ?? [:] }
        let all = interfaces(), global = value("State:/Network/Global/IPv4")
        let primary = (global["PrimaryInterface"] ?? value("State:/Network/Global/IPv6")["PrimaryInterface"]) as? String
        n.hostName = SCDynamicStoreCopyLocalHostName(store).map { "\($0).local" } ?? ""
        // VPN'lerin çoğu birincil arayüzü değiştirmeden yönlendirme ekler; asıl çıkış yönlendirme tablosundadır.
        let route = routeInterface() ?? primary
        n.active = route.flatMap { all[$0] }
        if n.usesVPN {
            n.physical = (primary.flatMap { isTunnel($0) ? nil : all[$0] })
                ?? all.values.filter { $0.name.hasPrefix("en") && !$0.ipv4.isEmpty }.min { $0.name < $1.name }
        }
        if let real = n.usesVPN ? n.physical : n.active {
            // Modemin adresi, arayüze ait servisin kaydındadır.
            let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPv4" as CFString) as? [String] ?? []
            n.router = keys.map(value).first { $0["InterfaceName"] as? String == real.name }?["Router"] as? String
            if CWWiFiClient.shared().interfaceNames()?.contains(real.name) == true { n.wifi = wifi(real.name) }
        }
        n.dns = value("State:/Network/Global/DNS")["ServerAddresses"] as? [String] ?? []
        let p = SCDynamicStoreCopyProxies(store) as? [String: Any] ?? [:]
        if p["HTTPSEnable"] as? Int == 1, let h = p["HTTPSProxy"] as? String { n.proxy = "\(h):\(p["HTTPSPort"] as? Int ?? 443)" }
        else if p["SOCKSEnable"] as? Int == 1, let h = p["SOCKSProxy"] as? String { n.proxy = "\(h):\(p["SOCKSPort"] as? Int ?? 1080) (SOCKS)" }
        else if p["ProxyAutoConfigEnable"] as? Int == 1 { n.proxy = "Otomatik yapılandırma" }
        return n
    }

    /// Dışarı giden bir bağlantının kullanacağı arayüz. Paket gönderilmez.
    private static func routeInterface() -> String? {
        let s = socket(AF_INET, SOCK_DGRAM, 0)
        guard s >= 0 else { return nil }
        defer { close(s) }
        var to = sockaddr_in()
        to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        to.sin_family = sa_family_t(AF_INET)
        to.sin_port = UInt16(443).bigEndian
        inet_pton(AF_INET, "1.1.1.1", &to.sin_addr)
        var me = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, size) } } == 0
            && withUnsafeMutablePointer(to: &me) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &size) } } == 0
        guard ok else { return nil }
        let mine = withUnsafePointer(to: &me) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { text($0) } }
        return interfaces().values.first { mine.map($0.ipv4.contains) ?? false }?.name
    }

    private static func text(_ a: UnsafePointer<sockaddr>) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func interfaces() -> [String: Interface] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [:] }
        defer { freeifaddrs(first) }
        var kinds: [String: String] = [:], macs: [String: String] = [:]
        for i in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] {
            if let n = SCNetworkInterfaceGetBSDName(i) as String? {
                kinds[n] = SCNetworkInterfaceGetLocalizedDisplayName(i) as String?
                macs[n] = SCNetworkInterfaceGetHardwareAddressString(i) as String?
            }
        }
        var found: [String: Interface] = [:]
        var next = first
        while let i = next {
            next = i.pointee.ifa_next
            let name = String(cString: i.pointee.ifa_name)
            guard let a = i.pointee.ifa_addr, i.pointee.ifa_flags & UInt32(IFF_UP) != 0, i.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var item = found[name] ?? Interface(name: name, kind: kinds[name] ?? (isTunnel(name) ? "VPN tüneli" : "Ağ"))
            switch Int32(a.pointee.sa_family) {
            case AF_INET:
                if let t = text(a) { item.ipv4.append(t) }
                if item.mask == nil { item.mask = i.pointee.ifa_netmask.flatMap { text($0) } }
            case AF_INET6:
                // fe80: yalnızca bu ağda geçerli bağlantı adresi
                if let t = text(a), !t.hasPrefix("fe80") { item.ipv6.append(t) }
            case AF_LINK:
                // getifaddrs burada gizlilik için sahte bir adres (02:00:00:00:00:00) verir.
                item.mac = macs[name].flatMap { $0.hasPrefix("02:00:00:00") ? nil : $0 }
                if let d = i.pointee.ifa_data { item.mtu = Int(d.load(as: if_data.self).ifi_mtu) }
            default: break
            }
            found[name] = item
        }
        return found
    }

    private static func wifi(_ name: String) -> WiFi? {
        guard let w = CWWiFiClient.shared().interface(withName: name), w.powerOn(), w.rssiValue() != 0 else { return nil }
        let standard = switch w.activePHYMode() {
        case .mode11a: "802.11a"
        case .mode11b: "802.11b"
        case .mode11g: "802.11g"
        case .mode11n: "Wi-Fi 4"
        case .mode11ac: "Wi-Fi 5"
        case .mode11ax: "Wi-Fi 6"
        case .mode11be: "Wi-Fi 7"
        default: ""
        }
        var channel = ""
        if let c = w.wlanChannel() {
            let band = switch c.channelBand { case .band2GHz: "2,4 GHz"; case .band5GHz: "5 GHz"; case .band6GHz: "6 GHz"; default: "" }
            channel = band.isEmpty ? "\(c.channelNumber)" : "\(c.channelNumber) (\(band))"
        }
        // Ağın adını macOS yalnızca konum izni olan uygulamalara verir.
        return WiFi(name: w.ssid(), signal: w.rssiValue(), noise: w.noiseMeasurement(), rate: w.transmitRate(), standard: standard, channel: channel)
    }
}

/// İnternetin gördüğü bilgiler; Cloudflare'in hız testi sunucusundan gelir.
nonisolated struct PublicNetwork: Equatable, Sendable {
    var ipv4: String?
    var ipv6: String?
    var asn: String?
    var provider: String?
    var place: String?
    var timezone: String?
    /// Testin yapıldığı Cloudflare merkezi (havalimanı kodu).
    var server: String?
    /// IP'nin ters DNS adı.
    var reverse: String?
    var tls: String?

    static func trace(_ text: String) -> [String: String] {
        Dictionary(text.split(separator: "\n").compactMap { l in
            let p = l.split(separator: "=", maxSplits: 1)
            return p.count == 2 ? (String(p[0]), String(p[1])) : nil
        }, uniquingKeysWith: { a, _ in a })
    }

    /// "14061 | US | arin | 2012-09-25 | DIGITALOCEAN-ASN - DigitalOcean, LLC, US" → "DigitalOcean, LLC"
    static func provider(_ record: String) -> String? {
        let parts = record.trimmingCharacters(in: CharacterSet(charactersIn: "\"\n ")).components(separatedBy: " | ")
        guard parts.count == 5 else { return nil }
        var name = parts[4]
        if let r = name.range(of: " - ") { name = String(name[r.upperBound...]) }
        return name.replacing(/, [A-Z]{2}$/, with: "")
    }

    static func country(_ code: String) -> String { Locale(identifier: "tr_TR").localizedString(forRegionCode: code) ?? code }
}
