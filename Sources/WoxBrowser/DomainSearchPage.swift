import AppKit
import SwiftUI

/// `wox://domain/ad`: bir adın boş olduğu uzantılar. Yazdıkça arar.
struct DomainSearchPage: View {
    let tab: Tab
    @Environment(Browser.self) private var browser
    @State private var text = ""
    @State private var isInvalid = false
    @State private var onlyFree = false
    @State private var retries = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        let search = browser.domains
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                PageSearchField(prompt: "Aklındaki adı yaz (ornek veya ornek.com)", text: $text).focused($isFocused).onSubmit(submit)
                Toggle("Yalnızca boşlar", isOn: $onlyFree).toggleStyle(.checkbox)
                Button("Yenile", systemImage: "arrow.clockwise") { retries += 1 }.labelStyle(.iconOnly).help("Yeniden bak").disabled(search.name.isEmpty)
            }
            .padding(.horizontal, 16)
            if isInvalid { Text("Alan adında yalnızca harf, rakam ve tire olabilir.").foregroundStyle(.red).padding(.horizontal, 16).padding(.top, 10) }
            if search.name.isEmpty || text.isEmpty {
                ContentUnavailableView("Bir ad yaz", systemImage: "globe", description: Text("Hangi uzantılarda boş olduğunu göstereyim."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        section("Sık kullanılanlar", search.mainDomains)
                        section("Benzer adlar", search.similar)
                        section("Diğer uzantılar", search.otherDomains)
                        HStack(spacing: 14) {
                            Text("Boş görünen bazı adlar ayrılmış ya da özel fiyatlı olabilir; kesin sonuç satın alırken belli olur.").foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Button("Instant Domain Search'te aç") { browser.newTab(url: DomainSearch.buyURL(search.name)) }
                        }
                        .font(.system(size: 13))
                    }
                    .padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 32)
                }
            }
        }
        .onChange(of: tab.url, initial: true) {
            // Sekmeye dönünce yazılan ad kalsın; adreste ad varsa o gelsin.
            text = InternalPage.searchName(tab.url) ?? (text.isEmpty ? search.name : text)
            isFocused = true
        }
        .task(id: "\(text)|\(retries)") {
            guard !text.isEmpty else { return isInvalid = false }
            // Her harfte sorulmasın.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            isInvalid = !search.set(text)
            if !isInvalid { await search.run(again: retries > 0) }
            if !Task.isCancelled { retries = 0 }
        }
    }

    /// Enter: ad adres çubuğuna da yazılır, sekme geri açılınca kalır.
    private func submit() {
        guard browser.domains.set(text) else { return isInvalid = true }
        tab.load(InternalPage.searchURL(browser.domains.extra.map { "\(browser.domains.name).\($0)" } ?? browser.domains.name))
    }

    @ViewBuilder private func section(_ title: String, _ list: [String]) -> some View {
        let shown = onlyFree ? list.filter { browser.domains.statuses[$0] == .free } : list
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.system(size: 15, weight: .semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                    ForEach(shown, id: \.self) { DomainRow(domain: $0, status: browser.domains.statuses[$0] ?? .checking, browser: browser) }
                }
            }
        }
    }
}

private struct DomainRow: View {
    let domain: String
    let status: DomainSearch.Status
    let browser: Browser

    var body: some View {
        let color: Color = status == .free ? .green : .secondary
        HStack(spacing: 12) {
            Group {
                switch status {
                case .checking: ProgressView().controlSize(.small)
                case .free: Image(systemName: "checkmark.circle.fill")
                case .taken: Image(systemName: "xmark.circle")
                case .unknown: Image(systemName: "questionmark.circle")
                }
            }
            .font(.system(size: 16)).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(domain).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(status == .taken ? .secondary : .primary)
                Text(label).font(.system(size: 12)).foregroundStyle(color)
            }
            Spacer(minLength: 4)
            switch status {
            case .free: Button("Satın Al") { browser.newTab(url: DomainSearch.buyURL(domain)) }.help("Fiyatları Instant Domain Search'te gösterir")
            case .taken: Button("Kimin?") { browser.lookUp(domain, .whois) }.help("Kayıt bilgisini gösterir")
            default: EmptyView()
            }
        }
        .controlSize(.regular)
        .padding(.horizontal, 14).frame(height: 56)
        .background(status == .free ? AnyShapeStyle(.green.opacity(0.1)) : AnyShapeStyle(.quaternary.opacity(0.35)), in: .rect(cornerRadius: 12))
        .contentShape(.rect)
        .contextMenu {
            Button("Kopyala") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(domain, forType: .string) }
            Button("Siteyi Aç") { browser.newTab(url: URL(string: "https://\(domain)")!) }
            Button("Alan Adı Sorgula") { browser.lookUp(domain, .dns) }
        }
    }

    private var label: String {
        switch status {
        case .checking: "Bakılıyor…"
        case .free: "Boş"
        case .taken: "Dolu"
        case .unknown: "Bakılamadı"
        }
    }
}
