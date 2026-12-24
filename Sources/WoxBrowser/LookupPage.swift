import AppKit
import SwiftUI

/// `wox://sorgu/ornek.com`: bir alan adının DNS, yönlendirme ve WHOIS bilgisi.
struct LookupPage: View {
    let tab: Tab
    let domain: String?
    @Environment(Browser.self) private var browser
    @State private var text = ""
    @State private var isInvalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                PageSearchField(prompt: "Alan adı veya IP yaz (ornek.com)", text: $text).onSubmit(search)
                Button("Sorgula", action: search).buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            if isInvalid { Text("Bu bir alan adına benzemiyor. Örneğin: ornek.com").foregroundStyle(.red).padding(.horizontal, 16).padding(.top, 10) }
            if let domain {
                Result(lookup: browser.lookup(for: domain), browser: browser)
            } else {
                ContentUnavailableView("Bir alan adı yaz", systemImage: "network", description: Text("Alt alan adlarını, DNS kayıtlarını, yönlendirmelerini ve kime kayıtlı olduğunu göstereyim."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: domain, initial: true) { text = domain ?? ""; isInvalid = false }
    }

    private func search() {
        guard let d = DomainLookup.domain(from: text) else { return isInvalid = true }
        isInvalid = false
        tab.load(InternalPage.lookupURL(d))
    }

    private struct Result: View {
        @Bindable var lookup: DomainLookup
        let browser: Browser

        var body: some View {
            HStack(spacing: 12) {
                Picker("Bölüm", selection: $lookup.section) {
                    ForEach(DomainLookup.Section.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button("Yenile", systemImage: "arrow.clockwise") { Task { await lookup.load(lookup.section, again: true) } }
                    .labelStyle(.iconOnly).help("Yeniden sorgula")
            }
            .padding(.horizontal, 16).padding(.vertical, 20)
            ScrollView {
                Group {
                    switch lookup.section {
                    case .subdomains:
                        if DomainLookup.isIP(lookup.domain) {
                            Text("IP adresinin alt alan adı olmaz; DNS veya WHOIS bölümüne bak.").foregroundStyle(.secondary).padding(.vertical, 40)
                        } else {
                            SubdomainsView(finder: lookup.subdomains, browser: browser)
                        }
                    case .dns: answer(lookup.dns) { DNSView(records: $0, domain: lookup.domain) }
                    case .redirects: answer(lookup.redirects) { HopsView(hops: $0) }
                    case .whois: answer(lookup.whois) { WhoisView(info: $0) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.bottom, 32)
            }
            // Bölüm ya da sekme değişince sorgu yarıda kesilmesin.
            .onChange(of: lookup.domain + lookup.section.rawValue, initial: true) { Task { await lookup.load(lookup.section) } }
        }

        @ViewBuilder private func answer<T, V: View>(_ a: DomainLookup.Answer<T>?, @ViewBuilder _ view: (T) -> V) -> some View {
            switch a {
            case nil, .loading: ProgressView("Soruluyor…").frame(maxWidth: .infinity).padding(.top, 80)
            case .failed(let message): Label(message, systemImage: "exclamationmark.triangle").font(.system(size: 15)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 80)
            case .ready(let value): view(value)
            }
        }
    }
}

/// Başlıklı, ferah kutu.
private struct Card<Content: View>: View {
    let title: String
    var note = ""
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(note).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            content
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 14))
    }
}

private struct DNSView: View {
    let records: [DNSRecord]
    let domain: String

    var body: some View {
        if records.isEmpty {
            Card(title: "Kayıt yok") { Text("\(domain) için hiçbir DNS kaydı bulunamadı. Alan adı kayıtlı olmayabilir.").foregroundStyle(.secondary) }
        }
        VStack(spacing: 14) {
            ForEach(DNSRecord.types.filter { t in records.contains { $0.type == t } }, id: \.self) { type in
                Card(title: type, note: DNSRecord.meaning(type)) {
                    ForEach(records.filter { $0.type == type }, id: \.self) { r in
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(r.value).font(.system(size: 14, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                if r.name != domain { Text(r.name).font(.system(size: 12)).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 0)
                            Text(verbatim: "\(r.ttl) sn").font(.system(size: 12)).monospacedDigit().foregroundStyle(.tertiary).help("Bu kaydın önbellekte tutulacağı süre (TTL)")
                        }
                    }
                }
            }
        }
    }
}

private struct HopsView: View {
    let hops: [Hop]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(hops.enumerated()), id: \.offset) { i, hop in
                let color: Color = hop.isRedirect ? .blue : hop.status < 300 ? .green : .orange
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 0) {
                        Text("\(hop.status)").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(color)
                            .frame(width: 52, height: 28).background(color.opacity(0.16), in: .capsule)
                        if i < hops.count - 1 { Rectangle().fill(.quaternary).frame(width: 2).frame(maxHeight: .infinity) }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(hop.url.absoluteString).font(.system(size: 15, weight: .medium)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Text([hop.meaning, hop.server.map { "Sunucu: \($0)" }, hop.hasHSTS ? "HSTS açık (hep https)" : nil].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    .padding(.top, 4).padding(.bottom, 30)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if hops.last?.isRedirect == true { Text("Yönlendirmeler bir sayfada durmadı.").foregroundStyle(.orange) }
            if hops.last?.url.scheme == "http" { Text("Site https'e geçmiyor; bağlantı şifresiz kalıyor.").foregroundStyle(.orange) }
        }
        .padding(.top, 6)
    }
}

private struct WhoisView: View {
    let info: Whois

    var body: some View {
        VStack(spacing: 14) {
            Card(title: info.domain, note: info.isRegistered ? "" : "Kayıtlı değil") {
                if !info.isRegistered {
                    Text("Bu alan adı kimseye kayıtlı görünmüyor.").foregroundStyle(.secondary)
                } else if info.isEmpty {
                    Text("Özet çıkarılamadı, ayrıntılar aşağıda.").foregroundStyle(.secondary)
                }
                if let v = info.owner { InfoRow("Sahibi", v) }
                if let v = info.registrar { InfoRow("Kayıt firması", v) }
                if let v = info.created { InfoRow("Kayıt tarihi", v) }
                if let v = info.updated { InfoRow("Son değişiklik", v) }
                if let v = info.expires { InfoRow("Bitiş tarihi", v) }
                if !info.servers.isEmpty { InfoRow("Ad sunucuları", info.servers.joined(separator: "\n")) }
                if !info.status.isEmpty { InfoRow("Durum", info.status.joined(separator: "\n")) }
            }
            Card(title: "Ham kayıt") {
                Button("Kopyala", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(info.raw, forType: .string)
                }
                Text(info.raw).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
