import AppKit
import SwiftUI
import WebKit

/// Düzenlenen çerezin alanları.
struct CookieDraft: Equatable {
    var name = ""
    var value = ""
    var domain = ""
    var path = "/"
    var expires: Date?
    var isSecure = false
    var isHTTPOnly = false
    var sameSite: String?

    init(domain: String) { self.domain = domain }

    init(_ c: HTTPCookie) {
        name = c.name
        value = c.value
        domain = c.domain
        path = c.path
        expires = c.expiresDate
        isSecure = c.isSecure
        isHTTPOnly = c.isHTTPOnly
        sameSite = c.sameSitePolicy?.rawValue
    }

    var cookie: HTTPCookie? {
        guard !name.isEmpty, !domain.isEmpty else { return nil }
        var p: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path.isEmpty ? "/" : path]
        if let expires { p[.expires] = expires }
        if isSecure { p[.secure] = "TRUE" }
        if isHTTPOnly { p[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let sameSite { p[.sameSitePolicy] = sameSite }
        return HTTPCookie(properties: p)
    }
}

enum CookieTools {
    /// Çerez bu siteye gönderilir mi? ".ornek.com" → "app.ornek.com"; "ornek.com" → yalnızca kendisi.
    static func applies(_ cookie: HTTPCookie, to host: String) -> Bool {
        let d = cookie.domain.lowercased(), h = host.lowercased()
        if d.hasPrefix(".") { return h == d.dropFirst() || h.hasSuffix(d) }
        return h == d
    }

    static func json(_ cookies: [HTTPCookie]) -> String {
        let list = cookies.map { c -> [String: Any] in
            var d: [String: Any] = ["name": c.name, "value": c.value, "domain": c.domain, "path": c.path,
                                    "secure": c.isSecure, "httpOnly": c.isHTTPOnly]
            if let e = c.expiresDate { d["expirationDate"] = Int(e.timeIntervalSince1970) }
            if let s = c.sameSitePolicy?.rawValue { d["sameSite"] = s }
            return d
        }
        let data = try? JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    /// Kimliği (ad, alan, yol) değişen çerezin eskisi silinir.
    static func replace(_ old: HTTPCookie?, with new: HTTPCookie, in store: WKHTTPCookieStore) async {
        if let old { await store.deleteCookie(old) }
        await store.setCookie(new)
    }

    static func copy(_ cookies: [HTTPCookie], to store: WKHTTPCookieStore) async {
        for c in cookies { await store.setCookie(c) }
    }
}

struct CookiesPage: View {
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager
    @State private var cookies: [HTTPCookie] = []
    @State private var selection: Set<String> = []
    @State private var query = ""
    @State private var showsAll = false
    @State private var editing: Editing?
    @State private var note = ""

    private struct Editing: Identifiable {
        let id = UUID()
        let original: HTTPCookie?
        var draft: CookieDraft
    }

    private static func id(_ c: HTTPCookie) -> String { "\(c.domain)|\(c.path)|\(c.name)" }

    private var host: String? { browser.active.url?.host() }
    private var store: WKHTTPCookieStore { browser.configuration.websiteDataStore.httpCookieStore }

    private var visible: [HTTPCookie] {
        let q = query.lowercased()
        return cookies.filter { c in
            (showsAll || host.map { CookieTools.applies(c, to: $0) } == true)
                && (q.isEmpty || c.name.lowercased().contains(q) || c.domain.lowercased().contains(q) || c.value.lowercased().contains(q))
        }
        .sorted { ($0.domain, $0.name) < ($1.domain, $1.name) }
    }

    var body: some View {
        let list = visible
        let chosen = selection.isEmpty ? list : list.filter { selection.contains(Self.id($0)) }
        VStack(spacing: 0) {
            HStack {
                Picker("Kapsam", selection: $showsAll) {
                    Text(host ?? "Açık site yok").tag(false)
                    Text("Bütün siteler").tag(true)
                }
                .labelsHidden().fixedSize()
                TextField("Çerez ara", text: $query).textFieldStyle(.roundedBorder)
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }.help("Listeyi yenile")
            }
            .padding(12)
            Divider()
            Table(list.map(Row.init), selection: $selection) {
                TableColumn("Ad") { Text($0.cookie.name).help($0.cookie.name) }.width(min: 90, ideal: 150)
                TableColumn("Değer") { Text($0.cookie.value).font(.system(size: 11, design: .monospaced)).help($0.cookie.value) }
                    .width(min: 100, ideal: 220)
                TableColumn("Alan") { Text($0.cookie.domain) }.width(min: 80, ideal: 130)
                TableColumn("Bitiş") { r in
                    Text(r.cookie.expiresDate.map { $0.formatted(.dateTime.day().month().year()) } ?? "Oturum")
                }
                .width(min: 80, ideal: 100)
                TableColumn("Özellik") { r in
                    Text([r.cookie.isSecure ? "Secure" : nil, r.cookie.isHTTPOnly ? "HttpOnly" : nil].compactMap(\.self).joined(separator: " "))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 100)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if ids.count == 1, let c = list.first(where: { ids.contains(Self.id($0)) }) {
                    Button("Düzenle…") { edit(c) }
                }
                if !ids.isEmpty { Button("Sil") { delete(list.filter { ids.contains(Self.id($0)) }) } }
            } primaryAction: { ids in
                if let c = list.first(where: { ids.contains(Self.id($0)) }) { edit(c) }
            }
            .onDeleteCommand { if !selection.isEmpty { delete(chosen) } }
            Divider()
            HStack {
                Button("Yeni…") { editing = Editing(original: nil, draft: CookieDraft(domain: host ?? "")) }
                Button("Sil") { delete(chosen) }.disabled(selection.isEmpty)
                Spacer()
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Button("JSON Kopyala") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(CookieTools.json(chosen), forType: .string)
                    note = "\(chosen.count) çerez kopyalandı"
                }
                .disabled(chosen.isEmpty)
                Menu(selection.isEmpty ? "Tümünü Profile Kopyala" : "Seçileni Profile Kopyala") {
                    ForEach(manager.cookieTargets(excluding: browser), id: \.profile.id) { t in
                        Button(t.profile.name) {
                            Task {
                                await CookieTools.copy(chosen, to: t.store.httpCookieStore)
                                note = "\(chosen.count) çerez “\(t.profile.name)” profiline kopyalandı"
                            }
                        }
                    }
                }
                .fixedSize()
                .disabled(chosen.isEmpty || manager.cookieTargets(excluding: browser).isEmpty)
            }
            .padding(12)
        }
        .task(id: "\(browser.activeID)\(host ?? "")") { await load() }
        .sheet(item: $editing) { e in
            CookieEditor(draft: e.draft, isNew: e.original == nil) { new in
                Task { await CookieTools.replace(e.original, with: new, in: store); await load() }
            }
        }
    }

    private struct Row: Identifiable {
        let cookie: HTTPCookie
        var id: String { CookiesPage.id(cookie) }
    }

    private func load() async { cookies = await store.allCookies() }
    private func edit(_ c: HTTPCookie) { editing = Editing(original: c, draft: CookieDraft(c)) }

    private func delete(_ list: [HTTPCookie]) {
        Task {
            for c in list { await store.deleteCookie(c) }
            selection = []
            await load()
        }
    }
}

private struct CookieEditor: View {
    @State var draft: CookieDraft
    let isNew: Bool
    let onSave: (HTTPCookie) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Ad", text: $draft.name)
                TextField("Değer", text: $draft.value, axis: .vertical).lineLimit(1...5)
                TextField("Alan", text: $draft.domain, prompt: Text("ornek.com veya .ornek.com"))
                TextField("Yol", text: $draft.path)
                Toggle("Bitiş tarihi var", isOn: Binding(get: { draft.expires != nil }, set: { draft.expires = $0 ? .now + 30 * 86400 : nil }))
                if let expires = draft.expires {
                    DatePicker("Bitiş", selection: Binding(get: { expires }, set: { draft.expires = $0 }))
                }
                Picker("SameSite", selection: $draft.sameSite) {
                    Text("Belirtilmemiş").tag(String?.none)
                    Text("Lax").tag(String?.some(HTTPCookieStringPolicy.sameSiteLax.rawValue))
                    Text("Strict").tag(String?.some(HTTPCookieStringPolicy.sameSiteStrict.rawValue))
                }
                Toggle("Secure", isOn: $draft.isSecure)
                Toggle("HttpOnly", isOn: $draft.isHTTPOnly)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Ekle" : "Kaydet") {
                    if let c = draft.cookie { onSave(c); dismiss() }
                }
                .keyboardShortcut(.defaultAction).disabled(draft.cookie == nil)
            }
            .padding(16)
        }
        .frame(width: 460, height: 460)
    }
}

/// Açık sayfanın localStorage ve sessionStorage içeriği.
enum WebStorage: String, CaseIterable, Identifiable {
    case local = "localStorage", session = "sessionStorage"
    var id: Self { self }

    func entries(in webView: WKWebView) async -> [String: String] {
        let r = try? await webView.callAsyncJavaScript("return Object.fromEntries(Object.entries(window[area]))",
                                                       arguments: ["area": rawValue], contentWorld: PageWatch.world)
        return r as? [String: String] ?? [:]
    }

    func set(_ key: String, _ value: String?, in webView: WKWebView) async {
        let script = value == nil ? "window[area].removeItem(key)" : "window[area].setItem(key, value)"
        _ = try? await webView.callAsyncJavaScript(script, arguments: ["area": rawValue, "key": key, "value": value ?? ""],
                                                   contentWorld: PageWatch.world)
    }
}

struct StoragePage: View {
    @Environment(Browser.self) private var browser
    @State private var area = WebStorage.local
    @State private var entries: [String: String] = [:]
    @State private var selected: String?
    @State private var query = ""
    @State private var key = ""
    @State private var value = ""

    var body: some View {
        let keys = entries.keys.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) || entries[$0]!.localizedCaseInsensitiveContains(query) }.sorted()
        VStack(spacing: 0) {
            HStack {
                Picker("Depo", selection: $area) { ForEach(WebStorage.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                TextField("Anahtar veya değer ara", text: $query).textFieldStyle(.roundedBorder)
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }.help("Yenile")
            }
            .padding(12)
            Divider()
            HSplitView {
                List(keys, id: \.self, selection: $selected) { k in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(k).lineLimit(1)
                        Text(entries[k] ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(minWidth: 180, idealWidth: 260)
                .overlay {
                    if keys.isEmpty {
                        ContentUnavailableView(browser.active.webView == nil ? "Açık sayfa yok" : "Boş", systemImage: "tray")
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Anahtar", text: $key).textFieldStyle(.roundedBorder)
                    TextEditor(text: $value).font(.system(size: 12, design: .monospaced))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) }
                    HStack {
                        Button("Yeni") { selected = nil; key = ""; value = "" }
                        Button("Sil") { save(nil) }.disabled(selected == nil)
                        Spacer()
                        Button("JSON'u Düzenle") { value = Self.pretty(value) ?? value }.disabled(Self.pretty(value) == nil)
                        Button("Kaydet") { save(value) }.disabled(key.isEmpty)
                    }
                }
                .padding(12)
                .frame(minWidth: 300, maxWidth: .infinity)
            }
        }
        .task(id: "\(browser.activeID)\(browser.active.url?.absoluteString ?? "")\(area)") { selected = nil; key = ""; value = ""; await load() }
        .onChange(of: selected) { if let s = selected { key = s; value = entries[s] ?? "" } }
    }

    private func load() async {
        guard let w = browser.active.webView else { return entries = [:] }
        entries = await area.entries(in: w)
    }

    private func save(_ new: String?) {
        guard let w = browser.active.webView else { return }
        let old = selected, name = key
        Task {
            if let old, old != name || new == nil { await area.set(old, nil, in: w) }
            if let new { await area.set(name, new, in: w) }
            await load()
            selected = new == nil ? nil : name
            if new == nil { key = ""; value = "" }
        }
    }

    static func pretty(_ s: String) -> String? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)),
              let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
}
