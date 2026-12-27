import SwiftUI
import UniformTypeIdentifiers

/// Giriş kutusunun altında açılan hesap listesi.
struct PasswordMenu: View {
    let browser: Browser
    private static let row: CGFloat = 46, foot: CGFloat = 36, width: CGFloat = 300
    @State private var ruler = Ruler()

    var body: some View {
        let assist = browser.active.assist
        ZStack {
            RulerView(ruler: ruler).allowsHitTesting(false)
            if let menu = assist.menu { placed(menu, assist) }
        }
    }

    private func placed(_ menu: PasswordAssist.Menu, _ assist: PasswordAssist) -> some View {
        GeometryReader { g in
            let area = CGRect(origin: ruler.origin, size: g.size)
            let height = CGFloat(min(menu.items.count, 5)) * Self.row + Self.foot + 13
            let width = min(max(Self.width, menu.field.width), 420, area.width - 16)
            let below = menu.field.maxY - area.minY + 4, above = menu.field.minY - area.minY - 4 - height
            let y = below + height > area.height && above > 0 ? above : below
            list(menu, assist)
                .frame(width: width, height: height)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
                .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                .offset(x: min(max(8, menu.field.minX - area.minX), area.width - width - 8), y: y)
        }
    }

    /// Listenin alanının pencere içindeki yeri. SwiftUI'nin genel koordinatları başlık çubuğu kadar kayabildiği için AppKit'e sorulur.
    final class Ruler {
        weak var view: NSView?
        var origin: CGPoint { view.flatMap { v in v.window?.contentView.map { $0.convert(v.bounds, from: v).origin } } ?? .zero }
    }

    private struct RulerView: NSViewRepresentable {
        let ruler: Ruler
        func makeNSView(context: Context) -> NSView {
            let v = NSView()
            ruler.view = v
            return v
        }
        func updateNSView(_ view: NSView, context: Context) { ruler.view = view }
    }

    private func list(_ menu: PasswordAssist.Menu, _ assist: PasswordAssist) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(menu.items.enumerated()), id: \.element.id) { i, item in
                            PasswordMenuRow(item: item, isSelected: menu.index == i, height: Self.row) { assist.pick(item) }.id(i)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: menu.index) { _, i in reader.scrollTo(i) }
            }
            Divider()
            Button { assist.closeMenu(); browser.show(.passwords) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "key.fill")
                    Text(menu.site).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 8)
                    Text("Şifreleri Yönet…").foregroundStyle(.tint)
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .padding(.horizontal, 14).frame(height: Self.foot).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct PasswordMenuRow: View {
    let item: SavedPassword
    let isSelected: Bool
    let height: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                SiteIcon(url: item.url, title: item.site, size: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.user.isEmpty ? "Kullanıcı adı yok" : item.user).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: "••••••••").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: height)
            .background(.quaternary.opacity(hovering || isSelected ? 1 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(item.user) hesabıyla doldur")
    }
}

/// "Bu şifre kaydedilsin mi?" bildirimi.
struct PasswordOfferView: View {
    let browser: Browser

    var body: some View {
        let assist = browser.active.assist
        ZStack {
            if let offer = assist.offer {
                PasswordOfferCard(offer: offer, assist: assist).id(offer.id).padding(14)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.25), value: assist.offer?.id)
    }
}

private struct PasswordOfferCard: View {
    let offer: PasswordAssist.Offer
    let assist: PasswordAssist
    @State private var user: String
    @State private var isShown = false

    init(offer: PasswordAssist.Offer, assist: PasswordAssist) {
        self.offer = offer
        self.assist = assist
        _user = State(initialValue: offer.user)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SiteIcon(url: URL(string: "https://\(offer.site)"), title: offer.site, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.isUpdate ? "Şifre güncellensin mi?" : "Bu şifre kaydedilsin mi?").font(.system(size: 14, weight: .semibold))
                    Text(offer.site).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                IconButton("xmark", "Şimdi değil") { assist.offer = nil }
            }
            TextField("Kullanıcı adı", text: $user).textFieldStyle(.roundedBorder).onSubmit { assist.save(offer, user: user) }
            HStack {
                Text(isShown ? offer.password : String(repeating: "•", count: 10)).font(.system(size: 13, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                IconButton(isShown ? "eye.slash" : "eye", isShown ? "Şifreyi gizle" : "Şifreyi göster") { isShown.toggle() }
            }
            .padding(.leading, 8)
            HStack(spacing: 8) {
                if !offer.isUpdate { Button("Bu Sitede Sorma") { assist.never(offer) }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                Button("Şimdi Değil") { assist.offer = nil }
                Button(offer.isUpdate ? "Güncelle" : "Kaydet") { assist.save(offer, user: user) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 340)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
        .shadow(color: .black.opacity(0.2), radius: 14, y: 5)
    }
}

/// `wox://sifreler`
struct PasswordsPage: View {
    @Environment(Browser.self) private var browser
    @State private var query = ""
    @State private var editing: PasswordDraft?
    @State private var deleting: SavedPassword?
    /// Şifresi açık görünen satırlar; kilit kapanınca hepsi gizlenir.
    @State private var shown: [SavedPassword.ID: String] = [:]
    @State private var copied: SavedPassword.ID?

    var body: some View {
        if let store = browser.passwords { content(store) } else {
            ContentUnavailableView("Geçici pencerede şifre tutulmaz", systemImage: "key.slash").frame(maxHeight: .infinity)
        }
    }

    private func content(_ store: PasswordStore) -> some View {
        let q = PaletteSearch.fold(query)
        let items = store.items.filter { q.isEmpty || PaletteSearch.fold($0.site).contains(q) || PaletteSearch.fold($0.user).contains(q) }
            .sorted { ($0.site, $0.user) < ($1.site, $1.user) }
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                PageSearchField(prompt: "Şifrelerde ara", text: $query)
                if store.lock.isOpen { Button("Kilitle", systemImage: "lock") { store.lock.close() } }
                Button("Ekle…") { editing = PasswordDraft() }
                Button("İçe Aktar…") { PasswordImporter.run(into: browser) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.bottom, 20)
            List {
                ForEach(items) { row($0, store) }
                if !store.never.isEmpty, query.isEmpty {
                    Section("Sorulmayan siteler") {
                        SiteExceptions(title: "şifre sorulmaz", sites: Binding(get: { store.never }, set: { store.never = $0 }))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .overlay {
                if store.items.isEmpty {
                    ContentUnavailableView("Kayıtlı şifre yok", systemImage: "key",
                                           description: Text("Bir siteye giriş yapınca kaydetmek isteyip istemediğin sorulur. Chrome'dan dışa aktardığın dosyayı da içe aktarabilirsin."))
                } else if items.isEmpty { ContentUnavailableView.search(text: query) }
            }
            Text("Şifrelerin yalnızca bu Mac'te şifreli durur ve başka bir bilgisayarda açılamaz.")
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 12)
        }
        .onChange(of: store.lock.isOpen) { _, open in if !open { shown = [:]; editing = nil } }
        .onChange(of: store.items) { shown = [:] }
        .sheet(item: $editing) { PasswordEditor(draft: $0, store: store) }
        .alert("Şifre silinsin mi?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("Sil", role: .destructive) { attempt { try store.delete([item.id]) } }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("\($0.site) sitesindeki \($0.user.isEmpty ? "hesabın" : "“\($0.user)” hesabının") şifresi silinecek. Geri alınamaz.") }
    }

    private func row(_ item: SavedPassword, _ store: PasswordStore) -> some View {
        HStack(spacing: 14) {
            SiteIcon(url: item.url, title: item.site, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.site).font(.system(size: 15)).lineLimit(1)
                Text(item.user.isEmpty ? "Kullanıcı adı yok" : item.user).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
            }
            Spacer(minLength: 12)
            if let password = shown[item.id] {
                Text(password).font(.system(size: 13, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            } else {
                Text(verbatim: "••••••••").foregroundStyle(.secondary)
            }
            IconButton(shown[item.id] == nil ? "eye" : "eye.slash", shown[item.id] == nil ? "Göster" : "Gizle") {
                if shown.removeValue(forKey: item.id) == nil { read(item, store) { shown[item.id] = $0 } }
            }
            IconButton(copied == item.id ? "checkmark" : "doc.on.doc", "Şifreyi Kopyala") {
                read(item, store) {
                    PasswordClipboard.copy($0)
                    copied = item.id
                    Task { try? await Task.sleep(for: .seconds(2)); if copied == item.id { copied = nil } }
                }
            }
            IconButton("pencil", "Düzenle") { read(item, store) { editing = PasswordDraft(item, password: $0) } }
            IconButton("trash", "Sil") { deleting = item }
        }
        .frame(height: 52)
        .contextMenu {
            if let url = item.url { Button("Siteyi Aç") { browser.newTab(url: url) } }
            Button("Kullanıcı Adını Kopyala") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.user, forType: .string)
            }
        }
    }

    private func read(_ item: SavedPassword, _ store: PasswordStore, then use: @escaping (String) -> Void) {
        Task {
            do { use(try await store.password(of: item)) } catch PasswordProblem.cancelled {} catch { browser.message = error.localizedDescription }
        }
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { browser.message = error.localizedDescription }
    }
}

struct PasswordDraft: Identifiable {
    let id = UUID()
    var old: SavedPassword?
    var site = "", user = "", password = ""

    init() {}
    init(_ item: SavedPassword, password: String) {
        old = item
        site = item.site
        user = item.user
        self.password = password
    }
}

private struct PasswordEditor: View {
    @State var draft: PasswordDraft
    let store: PasswordStore
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.old == nil ? "Şifre Ekle" : "Şifreyi Düzenle").font(.headline)
            Form {
                TextField("Site", text: $draft.site, prompt: Text("ornek.com"))
                TextField("Kullanıcı adı", text: $draft.user)
                TextField("Şifre", text: $draft.password).font(.system(.body, design: .monospaced))
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Kaydet", action: save).keyboardShortcut(.defaultAction).disabled(draft.site.isEmpty || draft.password.isEmpty)
            }
        }
        .padding(20).frame(width: 400)
    }

    private func save() {
        guard let site = PasswordSite.key(typed: draft.site) else {
            problem = "Geçerli bir site yaz, örneğin ornek.com. Güvensiz (http) siteler için şifre saklanmaz."
            return
        }
        let user = draft.user.trimmingCharacters(in: .whitespacesAndNewlines)
        if let same = store.item(site, user), same.id != draft.old?.id {
            problem = "Bu sitede aynı kullanıcı adıyla kayıtlı bir şifre zaten var."
            return
        }
        do {
            if let old = draft.old { try store.replace(old, site: site, user: user, password: draft.password) }
            else { try store.set(draft.password, site: site, user: user) }
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

enum PasswordClipboard {
    /// Pano geçmişi tutan uygulamalar kaydetmesin; bir dakika sonra başka bir şey kopyalanmadıysa silinir.
    static func copy(_ password: String, to board: NSPasteboard = .general, clearAfter delay: Duration = .seconds(60)) {
        board.clearContents()
        board.setString(password, forType: .string)
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        let count = board.changeCount
        Task {
            try? await Task.sleep(for: delay)
            if board.changeCount == count { board.clearContents() }
        }
    }
}

enum PasswordImporter {
    static func run(into browser: Browser) {
        guard let store = browser.passwords else { return }
        let panel = NSOpenPanel()
        panel.title = "Şifreleri İçe Aktar"
        panel.message = "Chrome'da Ayarlar › Google Şifre Yöneticisi › Ayarlar › Şifreleri dışa aktar ile indirdiğin CSV dosyasını seç."
        panel.prompt = "İçe Aktar"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.directoryURL = .downloadsDirectory
        guard panel.runModal() == .OK, let file = panel.url else { return }
        guard let data = try? Data(contentsOf: file) else { return browser.message = "Dosya okunamadı." }
        guard let rows = PasswordCSV.parse(String(decoding: data, as: UTF8.self)) else {
            return browser.message = "Bu dosyada şifre listesi bulunamadı."
        }
        let count: PasswordStore.ImportCount
        do { count = try store.add(rows) } catch { return browser.message = "Şifreler alınamadı. \(error.localizedDescription)" }

        let a = NSAlert()
        a.messageText = summary(count)
        guard count.added + count.known > 0 else { a.runModal(); return }
        a.informativeText = "Seçtiğin dosyada şifrelerin açık yazıyor; onu açan herkes okuyabilir. Çöp Sepeti'ne taşınsın mı? Tamamen silmek için sepeti de boşalt."
        a.addButton(withTitle: "Çöp Sepeti'ne Taşı")
        a.addButton(withTitle: "Dosya Kalsın")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        do { try FileManager.default.trashItem(at: file, resultingItemURL: nil) } catch {
            browser.message = "Dosya taşınamadı: \(error.localizedDescription)"
        }
    }

    static func summary(_ c: PasswordStore.ImportCount) -> String {
        [c.added > 0 ? "\(c.added) şifre alındı." : "Yeni şifre yok.",
         c.known > 0 ? "Zaten kayıtlı \(c.known) hesaba dokunulmadı." : nil,
         c.skipped > 0 ? "Güvenli bir site adresi ya da şifresi olmayan \(c.skipped) kayıt atlandı." : nil].compactMap(\.self).joined(separator: " ")
    }
}
