import SwiftUI
import UniformTypeIdentifiers

/// Onay ya da kısa bir metin isteyen soru.
struct SQLPrompt: Identifiable {
    let id = UUID()
    var title: String
    var message = ""
    /// Yazı kutusunun ilk metni; nil ise kutu yok, yalnızca onay.
    var field: String?
    var button: String
    var isDestructive = false
    var run: (String) -> Void
}

struct SQLExportRequest: Identifiable {
    enum Source {
        case table(database: String, table: String, isView: Bool, clause: String)
        case rows(columns: [SQLColumn], rows: [[SQLValue]])
        case database(String)
    }
    let id = UUID()
    let source: Source
    /// Dosyanın önerilen adı ve INSERT'lerdeki tablo adı.
    let name: String
    let title: String
}

struct SQLImportRequest: Identifiable {
    let id = UUID()
    let database: String, table: String
    let url: URL
    let fields: [String]
}

struct SQLFileRequest: Identifiable {
    let id = UUID()
    let database: String
    let url: URL
}

struct SQLCellRef: Identifiable {
    let id = UUID()
    let grid: SQLGridData
    let row: Int, column: Int
    /// Düzenlenebilir tablo sekmesi; yoksa yalnızca gösterilir.
    let pane: SQLTablePane?
}

/// Çalışma alanının açık pencereleri; alt görünümler buradan açar.
@Observable
final class SQLUI {
    var prompt: SQLPrompt?
    var export: SQLExportRequest?
    var importing: SQLImportRequest?
    var file: SQLFileRequest?
    var cell: SQLCellRef?
    var statements: String?
}

private func sqlTime(_ d: Duration) -> String {
    let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    return ms < 1000 ? "\(Int(ms.rounded())) ms" : String(format: "%.2f sn", ms / 1000).replacing(".", with: ",")
}

/// Bir veritabanı sekmesinin içeriği: solda nesneler, sağda tablo ve sorgu sekmeleri.
struct SQLWorkspace: View {
    let tab: Tab
    let serverID: SQLServer.ID
    @Environment(Browser.self) private var browser

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let session = tab.database {
                let hasContent = !session.databases.isEmpty
                if hasContent {
                    SQLWorkspaceBody(session: session, fontSize: 12 * browser.zoom(for: tab.url))
                        .disabled(session.state != .connected)
                        .opacity(session.state == .connected ? 1 : 0.4)
                }
                SQLConnectOverlay(session: session, isAlone: !hasContent)
            } else {
                ContentUnavailableView {
                    Label("Bu sunucu silinmiş", systemImage: "cylinder.split.1x2")
                } actions: { Button("Sunucuları Göster") { browser.show(.sql) } }
            }
        }
        .onAppear { tab.openDatabase() }
    }
}

/// Bağlanma durumu: bağlan düğmesi, ilerleme, şifre ve SSH soruları, kopma bildirimi.
private struct SQLConnectOverlay: View {
    let session: SQLSession
    let isAlone: Bool
    @Environment(Browser.self) private var browser
    @State private var password = ""
    @State private var remembers = true
    @FocusState private var focused: Bool

    var body: some View {
        if let q = session.tunnel?.question, let hop = session.tunnel?.server {
            SSHQuestionCard(question: q, server: hop) { session.tunnel?.answer($0) }.id(q.id)
        } else {
            switch session.state {
            case .connected: EmptyView()
            case .idle:
                OverlayCard {
                    DatabaseIcon(size: 48, isLive: false)
                    Text(session.server.displayName).font(.system(size: 17, weight: .semibold))
                    Text(session.server.address).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    Button("Bağlan") { session.start() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            case .connecting(let text):
                VStack { Spacer(); OverlayBar { ProgressView().controlSize(.small); Text(text); Button("Vazgeç") { session.end() } } }
            case .password(let retry):
                OverlayCard {
                    Image(systemName: "lock").font(.system(size: 28)).foregroundStyle(.tint)
                    Text(session.server.displayName).font(.system(size: 16, weight: .semibold))
                    Text(retry ? "Sunucu kullanıcı adını ya da şifreyi kabul etmedi." : "\(session.server.user) kullanıcısının şifresi")
                        .font(.system(size: 13)).foregroundStyle(retry ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).multilineTextAlignment(.center)
                    SecureField("Şifre", text: $password).textFieldStyle(.roundedBorder).focused($focused).onSubmit(connect)
                    if !browser.isTemporary { Toggle("Şifreyi kaydet", isOn: $remembers).font(.system(size: 12)) }
                    HStack {
                        Button("Vazgeç") { session.end(); password = "" }.keyboardShortcut(.cancelAction)
                        Button("Düzenle…") { edit() }
                        Button("Bağlan", action: connect).buttonStyle(.borderedProminent)
                    }
                }
                .onAppear { focused = true }
            case .ended(let message):
                VStack {
                    Spacer()
                    OverlayBar {
                        Image(systemName: message == nil ? "bolt.slash" : "exclamationmark.triangle.fill").foregroundStyle(message == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        Text(message ?? "Bağlantı kapalı.").fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        Button("Düzenle…") { edit() }
                        Button("Yeniden Bağlan") { session.restart() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }
                    if isAlone { Spacer() }
                }
            }
        }
    }

    private func connect() {
        let typed = password
        password = ""
        session.start(password: typed, remember: remembers && !browser.isTemporary)
    }

    private func edit() {
        let id = session.server.id
        browser.show(.sql)
        DispatchQueue.main.async { browser.editingDatabase = browser.sql.item(id) }
    }
}

private struct SQLWorkspaceBody: View {
    @Bindable var session: SQLSession
    let fontSize: CGFloat
    @State private var ui = SQLUI()
    @State private var sidebarWidth: CGFloat = 250
    @State private var dragged: CGFloat?
    @State private var promptText = ""

    var body: some View {
        HStack(spacing: 0) {
            SQLSidebar(session: session).frame(width: dragged ?? sidebarWidth)
            Divider()
                .overlay {
                    SplitHandle(onMove: { dragged = max(170, min((dragged ?? sidebarWidth) + $0, 520)) }, onEnd: {
                        if let dragged { sidebarWidth = dragged }
                        dragged = nil
                    })
                    .frame(width: 9)
                }
                .zIndex(1)
            VStack(spacing: 0) {
                SQLPaneBar(session: session)
                Divider()
                ZStack {
                    if session.panes.isEmpty {
                        ContentUnavailableView {
                            Label("Bir tablo seç ya da sorgu yaz", systemImage: "tablecells")
                        } description: { Text("Soldan bir tabloya tıklayınca verisi açılır; sağ tıklayınca dışa aktarma, içe aktarma ve diğer işlemler çıkar.") } actions: {
                            Button("Yeni Sorgu") { session.newQuery() }.buttonStyle(.borderedProminent)
                        }
                    }
                    // Sekmeler arasında geçerken kaydırma yeri ve geri alma geçmişi kalsın diye hepsi yaşar.
                    ForEach(session.panes) { pane in
                        let isShown = pane.id == session.selected
                        Group {
                            switch pane {
                            case .table(let p): SQLTableView(pane: p, fontSize: fontSize)
                            case .query(let p): SQLQueryView(pane: p, fontSize: fontSize)
                            }
                        }
                        .opacity(isShown ? 1 : 0)
                        .allowsHitTesting(isShown)
                        .disabled(!isShown)         // gizli sekmenin kısayolları çalışmasın
                        .accessibilityHidden(!isShown)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environment(ui)
        .overlay(alignment: .bottom) {
            if let notice = session.notice {
                Label(notice, systemImage: "exclamationmark.circle").font(.system(size: 13)).lineLimit(4).textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
                    .padding(16).frame(maxWidth: 640)
                    .onTapGesture { session.notice = nil }
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(7))
                        if !Task.isCancelled, session.notice == notice { session.notice = nil }
                    }
            }
        }
        .sheet(item: $session.job) { job in SQLJobSheet(job: job) { session.job = nil } }
        .sheet(item: $ui.export) { SQLExportSheet(request: $0, session: session) }
        .sheet(item: $ui.importing) { SQLImportSheet(request: $0, session: session) }
        .sheet(item: $ui.file) { SQLFileSheet(request: $0, session: session) }
        .sheet(item: $ui.cell) { ref in
            let row = ref.grid.rows.indices.contains(ref.row) ? ref.grid.rows[ref.row] : nil
            SQLCellSheet(column: ref.grid.columns[ref.column], value: row?.cells[ref.column] ?? .null,
                         save: ref.pane != nil && ref.grid.isEditable && row?.isDeleted == false ? { ref.grid.set($0, row: ref.row, column: ref.column) } : nil)
        }
        .sheet(isPresented: Binding(get: { ui.statements != nil }, set: { if !$0 { ui.statements = nil } })) {
            SQLTextSheet(title: "Uygulanacak SQL", text: ui.statements ?? "")
        }
        .alert(ui.prompt?.title ?? "", isPresented: Binding(get: { ui.prompt != nil }, set: { if !$0 { ui.prompt = nil } }), presenting: ui.prompt) { p in
            if p.field != nil { TextField("", text: $promptText) }
            Button(p.button, role: p.isDestructive ? .destructive : nil) { p.run(promptText.trimmingCharacters(in: .whitespacesAndNewlines)) }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text($0.message) }
        .onChange(of: ui.prompt?.id) { promptText = ui.prompt?.field ?? "" }
    }
}

// MARK: Kenar çubuğu

private struct SQLSideRow<Menu: View>: View {
    let title: String
    let symbol: String
    var indent: CGFloat = 0
    var isSelected = false
    var isDim = false
    /// Açılır satırlarda ok: açık mı?
    var isExpanded: Bool?
    var isBusy = false
    let action: () -> Void
    @ViewBuilder let menu: Menu
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Group {
                    if let isExpanded { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(isExpanded ? 90 : 0)) } else { Color.clear }
                }
                .frame(width: 10)
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(isDim ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint)).frame(width: 16)
                Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).foregroundStyle(isDim ? .secondary : .primary)
                Spacer(minLength: 2)
                if isBusy { ProgressView().controlSize(.mini) }
            }
            .padding(.leading, 6 + indent).padding(.trailing, 6).frame(height: 26)
            .background(isSelected ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.quaternary.opacity(hovering ? 0.9 : 0)), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu { menu }
    }
}

private struct SQLSidebar: View {
    @Bindable var session: SQLSession
    @Environment(SQLUI.self) private var ui

    var body: some View {
        let q = PaletteSearch.fold(session.search)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                DatabaseIcon(size: 28, isLive: session.state == .connected)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.server.displayName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 3) {
                        Image(systemName: session.isSecure ? "lock.fill" : "lock.open").font(.system(size: 8))
                            .help(session.isSecure ? "Bağlantı şifreli (TLS)" : session.tunnel != nil ? "SSH tüneli içinde" : "Bağlantı şifresiz")
                        Text(session.product).lineLimit(1)
                    }
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                IconButton("arrow.clockwise", "Listeyi yenile") { session.refresh() }
                Menu {
                    Button("Yeni Sorgu", systemImage: "text.alignleft") { session.newQuery() }
                    Button("Yeni Veritabanı…", systemImage: "plus") { createDatabase() }
                    Divider()
                    Button("Bağlantıyı Kes", systemImage: "bolt.slash") { session.end() }
                } label: { Image(systemName: "plus").font(.system(size: 13, weight: .medium)).frame(width: 28, height: 28).contentShape(.circle) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Yeni sorgu, yeni veritabanı")
            }
            .padding(.leading, 10).padding(.trailing, 4).frame(height: 44)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Tablo ara", text: $session.search).textFieldStyle(.plain).font(.system(size: 12))
                if !session.search.isEmpty { Button { session.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain) }
            }
            .padding(.horizontal, 8).frame(height: 26)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 7))
            .padding(.horizontal, 8).padding(.bottom, 6)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(session.databases) { d in
                        let tables = (d.tables ?? []).filter { q.isEmpty || PaletteSearch.fold($0.name).contains(q) }
                        if q.isEmpty || !tables.isEmpty || PaletteSearch.fold(d.name).contains(q) {
                            SQLSideRow(title: d.name, symbol: "cylinder", isDim: d.isSystem, isExpanded: d.isExpanded, isBusy: d.isLoading) { session.toggle(d) } menu: { databaseMenu(d) }
                            if d.isExpanded {
                                ForEach(tables) { t in
                                    let isOpen = session.activePane?.table.map { $0.database == d.name && $0.table == t.name } ?? false
                                    SQLSideRow(title: t.name, symbol: t.isView ? "eye" : "tablecells", indent: 16, isSelected: isOpen) { session.open(t, in: d.name) } menu: { tableMenu(t, d) }
                                }
                                if let problem = d.problem { Text(problem).font(.system(size: 11)).foregroundStyle(.red).padding(.leading, 38).padding(.vertical, 3) }
                                else if d.tables?.isEmpty == true { Text("Tablo yok").font(.system(size: 11)).foregroundStyle(.tertiary).padding(.leading, 38).padding(.vertical, 3) }
                            }
                        }
                    }
                    let saved = session.store.queries(of: session.server.id).filter { q.isEmpty || PaletteSearch.fold($0.name).contains(q) }
                    if !saved.isEmpty {
                        Text("KAYITLI SORGULAR").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary).padding(.leading, 10).padding(.top, 14).padding(.bottom, 3)
                        ForEach(saved) { s in
                            SQLSideRow(title: s.name, symbol: "text.alignleft", isSelected: session.activePane?.query?.savedID == s.id) { session.open(s) } menu: {
                                Button("Aç") { session.open(s) }
                                Button("Yeniden Adlandır…") {
                                    ui.prompt = SQLPrompt(title: "Sorguyu Yeniden Adlandır", field: s.name, button: "Kaydet") { name in
                                        guard !name.isEmpty else { return }
                                        var new = s
                                        new.name = name
                                        do { try session.store.save(new) } catch { session.notice = error.localizedDescription }
                                        session.panes.first { $0.query?.savedID == s.id }?.query?.load(new)
                                    }
                                }
                                Divider()
                                Button("Sil…", role: .destructive) {
                                    ui.prompt = SQLPrompt(title: "“\(s.name)” silinsin mi?", message: "Kayıtlı sorgu listeden silinir.", button: "Sil", isDestructive: true) { _ in
                                        do { try session.store.deleteQuery(s.id) } catch { session.notice = error.localizedDescription }
                                        session.panes.first { $0.query?.savedID == s.id }?.query?.forget()
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(6)
            }
        }
        .background(.quaternary.opacity(0.22))
    }

    private func createDatabase() {
        ui.prompt = SQLPrompt(title: "Yeni Veritabanı", message: "Veritabanı utf8mb4 karakter kümesiyle oluşturulur.", field: "", button: "Oluştur") { name in
            guard !name.isEmpty else { return }
            Task { await session.change("CREATE DATABASE \(SQLText.id(name)) CHARACTER SET utf8mb4") }
        }
    }

    @ViewBuilder private func databaseMenu(_ d: SQLDatabase) -> some View {
        Button("Yeni Sorgu", systemImage: "text.alignleft") { session.newQuery(database: d.name) }
        Button("Yenile", systemImage: "arrow.clockwise") { Task { await session.loadTables(d) } }
        Divider()
        Button("SQL Dosyası Çalıştır…", systemImage: "square.and.arrow.down") {
            let panel = NSOpenPanel()
            panel.title = "SQL Dosyası Seç"
            panel.allowedContentTypes = [UTType(filenameExtension: "sql") ?? .plainText, .plainText]
            if panel.runModal() == .OK, let url = panel.url { ui.file = SQLFileRequest(database: d.name, url: url) }
        }
        Button("Veritabanını Dışa Aktar…", systemImage: "square.and.arrow.up") {
            ui.export = SQLExportRequest(source: .database(d.name), name: d.name, title: "“\(d.name)” veritabanını dışa aktar")
        }
        Divider()
        Button("Adı Kopyala", systemImage: "doc.on.doc") { copy(d.name) }
        Button("Veritabanını Sil…", systemImage: "trash", role: .destructive) {
            ui.prompt = SQLPrompt(title: "“\(d.name)” veritabanı silinsin mi?", message: "İçindeki bütün tablolar ve veriler kalıcı olarak silinir. Bu işlem geri alınamaz. Onaylamak için veritabanının adını yaz.",
                                  field: "", button: "Kalıcı Olarak Sil", isDestructive: true) { typed in
                guard typed == d.name else { session.notice = "Ad eşleşmedi; veritabanı silinmedi."; return }
                Task { await session.dropDatabase(d.name) }
            }
        }
        .disabled(d.isSystem)
    }

    @ViewBuilder private func tableMenu(_ t: SQLTable, _ d: SQLDatabase) -> some View {
        Button("Veriyi Aç", systemImage: "tablecells") { session.open(t, in: d.name) }
        Button("Yapıyı Göster", systemImage: "list.bullet.rectangle") { session.open(t, in: d.name, mode: .columns) }
        Button("Yeni Sorgu", systemImage: "text.alignleft") { session.newQuery(database: d.name, text: "SELECT * FROM \(SQLText.id(t.name)) LIMIT 100;") }
        Divider()
        if !t.isView {
            Button("İçe Aktar (CSV, JSON)…", systemImage: "square.and.arrow.down") { SQLImportSheet.choose(for: t.name, in: d.name, session: session, ui: ui) }
        }
        Button("Dışa Aktar…", systemImage: "square.and.arrow.up") {
            ui.export = SQLExportRequest(source: .table(database: d.name, table: t.name, isView: t.isView, clause: ""), name: t.name, title: "“\(t.name)” tablosunu dışa aktar")
        }
        Divider()
        Button("Adı Kopyala", systemImage: "doc.on.doc") { copy(t.name) }
        if !t.isView {
            Button("Yeniden Adlandır…", systemImage: "pencil") {
                ui.prompt = SQLPrompt(title: "Tabloyu Yeniden Adlandır", field: t.name, button: "Kaydet") { name in
                    if !name.isEmpty, name != t.name { Task { await session.rename(t, in: d.name, to: name) } }
                }
            }
            Button("Boşalt…", systemImage: "eraser") {
                ui.prompt = SQLPrompt(title: "“\(t.name)” boşaltılsın mı?", message: "Tablodaki bütün satırlar kalıcı olarak silinir (TRUNCATE); tablonun kendisi kalır. Bu işlem geri alınamaz.",
                                      button: "Boşalt", isDestructive: true) { _ in Task { await session.truncate(t, in: d.name) } }
            }
        }
        Button("Sil…", systemImage: "trash", role: .destructive) {
            ui.prompt = SQLPrompt(title: "“\(t.name)” silinsin mi?", message: t.isView ? "Görünüm silinir; verilere bir şey olmaz." : "Tablo ve içindeki bütün veriler kalıcı olarak silinir (DROP). Bu işlem geri alınamaz.",
                                  button: "Kalıcı Olarak Sil", isDestructive: true) { _ in Task { await session.drop(t, in: d.name) } }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: İç sekmeler

private struct SQLPaneBar: View {
    let session: SQLSession
    @Environment(SQLUI.self) private var ui

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(session.panes) { pane in
                        SQLPaneChip(pane: pane, isSelected: pane.id == session.selected, select: { session.selected = pane.id }, close: { close(pane) })
                            .contextMenu {
                                Button("Kapat") { close(pane) }
                                Button("Diğerlerini Kapat") { for p in session.panes where p.id != pane.id && !p.isDirty { session.close(p) } }
                            }
                    }
                }
                .padding(.horizontal, 6)
            }
            IconButton("plus", "Yeni sorgu") { session.newQuery() }.padding(.trailing, 6)
        }
        .frame(height: 36)
    }

    private func close(_ pane: SQLPane) {
        guard pane.isDirty else { return session.close(pane) }
        ui.prompt = SQLPrompt(title: "“\(pane.title)” kapatılsın mı?", message: pane.table != nil ? "Uygulanmamış değişiklikler kaybolur." : "Kaydedilmemiş sorgu metni kaybolur.",
                              button: "Kapat", isDestructive: true) { _ in session.close(pane) }
    }
}

private struct SQLPaneChip: View {
    let pane: SQLPane
    let isSelected: Bool
    let select: () -> Void, close: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: pane.symbol).font(.system(size: 11)).foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text(pane.title).font(.system(size: 12, weight: isSelected ? .medium : .regular)).lineLimit(1)
            Button(action: close) {
                Image(systemName: pane.isDirty && !hovering ? "circle.fill" : "xmark").font(.system(size: pane.isDirty && !hovering ? 6 : 8, weight: .bold))
                    .foregroundStyle(.secondary).frame(width: 16, height: 16).contentShape(.rect)
            }
            .buttonStyle(.plain).opacity(hovering || isSelected || pane.isDirty ? 1 : 0)
            .help("Sekmeyi kapat")
        }
        .padding(.leading, 10).padding(.trailing, 5).frame(height: 26).frame(maxWidth: 220)
        .background(.quaternary.opacity(isSelected ? 1 : hovering ? 0.5 : 0), in: .rect(cornerRadius: 7))
        .contentShape(.rect)
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(pane.title)
    }
}

// MARK: Tablo sekmesi

private struct SQLTableView: View {
    @Bindable var pane: SQLTablePane
    let fontSize: CGFloat
    @Environment(SQLUI.self) private var ui

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if pane.mode == .data {
                if pane.showsFilter {
                    Divider()
                    SQLFilterBar(pane: pane)
                }
                if pane.grid.hasChanges || pane.saveProblem != nil {
                    Divider()
                    pending
                }
            }
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            status
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Picker("Bölüm", selection: $pane.mode) {
                ForEach(SQLTablePane.Mode.allCases.filter { !pane.isView || ![.indexes, .relations].contains($0) }, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if pane.mode == .data {
                Button { pane.refresh() } label: { Label("Yenile", systemImage: "arrow.clockwise") }.help("Veriyi yeniden oku").disabled(pane.grid.hasChanges)
                Button { pane.showsFilter.toggle() } label: {
                    Label(pane.activeFilters > 0 ? "Süz (\(pane.activeFilters))" : "Süz", systemImage: pane.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .help("Koşul ekleyerek satırları süz")
                if !pane.isView {
                    Button { pane.grid.addRow() } label: { Label("Satır Ekle", systemImage: "plus") }.help("Sona boş bir satır ekle")
                    Button { pane.grid.delete(pane.grid.selection) } label: { Label("Sil", systemImage: "minus") }
                        .help("Seçili satırları sil").disabled(pane.grid.selection.isEmpty)
                }
            } else {
                Button { pane.reloadStructure() } label: { Label("Yenile", systemImage: "arrow.clockwise") }
            }
            Spacer(minLength: 4)
            if pane.isLoading || pane.isSaving { ProgressView().controlSize(.small) }
            if !pane.isView {
                Button { SQLImportSheet.choose(for: pane.table, in: pane.database, session: pane.session, ui: ui) } label: { Label("İçe Aktar", systemImage: "square.and.arrow.down") }
                    .help("CSV ya da JSON dosyasındaki satırları bu tabloya ekle")
            }
            Menu {
                Button("Tablonun Tamamı…") { export("", "“\(pane.table)” tablosunu dışa aktar") }
                if pane.isFiltered { Button("Süzülmüş Satırlar…") { export(pane.appliedWhere, "Süzülmüş satırları dışa aktar") } }
                if !pane.grid.selection.isEmpty {
                    Button("Seçili \(pane.grid.selection.count) Satır…") { exportSelection() }
                }
            } label: { Label("Dışa Aktar", systemImage: "square.and.arrow.up") }
                .fixedSize().help("CSV, JSON ya da SQL olarak kaydet")
        }
        .labelStyle(.titleAndIcon).controlSize(.small)
        .padding(.horizontal, 10).frame(height: 38)
    }

    private func export(_ clause: String, _ title: String) {
        ui.export = SQLExportRequest(source: .table(database: pane.database, table: pane.table, isView: pane.isView, clause: clause), name: pane.table, title: title)
    }

    private func exportSelection() {
        let rows = pane.grid.selection.filter(pane.grid.rows.indices.contains).map { pane.grid.rows[$0].cells }
        ui.export = SQLExportRequest(source: .rows(columns: pane.grid.columns, rows: rows), name: pane.table, title: "Seçili \(rows.count) satırı dışa aktar")
    }

    private var pending: some View {
        HStack(spacing: 10) {
            if let problem = pane.saveProblem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(problem).font(.system(size: 12)).lineLimit(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                Image(systemName: "pencil.circle.fill").foregroundStyle(.tint)
                Text("\(pane.grid.changeCount) değişiklik uygulanmayı bekliyor").font(.system(size: 12, weight: .medium))
                if pane.keys.isEmpty { Text("Bu tabloda birincil anahtar yok; satırlar bütün değerleriyle eşleştirilir.").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if pane.grid.hasChanges {
                Button("SQL'i Göster") { ui.statements = pane.pendingStatements.map { $0.sql + ";" }.joined(separator: "\n") }
                Button("Geri Al") { pane.discard() }
                Button("Uygula") { Task { await pane.apply() } }.buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command).disabled(pane.isSaving)
                    .help("Değişiklikleri veritabanına yaz (⌘S)")
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.tint.opacity(0.08))
    }

    @ViewBuilder private var content: some View {
        switch pane.mode {
        case .data:
            if let problem = pane.problem {
                ContentUnavailableView {
                    Label("Tablo okunamadı", systemImage: "exclamationmark.triangle")
                } description: { Text(problem).textSelection(.enabled) } actions: {
                    if pane.isFiltered || pane.activeFilters > 0 { Button("Süzmeyi Temizle") { pane.clearFilter() } }
                    Button("Yeniden Dene") { pane.reload() }
                }
            } else {
                SQLGrid(pane.grid, sort: pane.sort, onSort: { pane.sort(by: $0) }, onType: pane.isView ? nil : { pane.type($0, row: $1, column: $2) },
                        onOpen: { ui.cell = SQLCellRef(grid: pane.grid, row: $0, column: $1, pane: pane.isView ? nil : pane) }, menu: menu,
                        onSave: pane.isView ? nil : { Task { await pane.apply() } }, fontSize: fontSize)
                    .overlay {
                        if pane.grid.rows.isEmpty, !pane.isLoading {
                            VStack(spacing: 6) {
                                Text(pane.isFiltered ? "Koşula uyan satır yok" : "Tablo boş").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                                if pane.isFiltered { Button("Süzmeyi Temizle") { pane.clearFilter() }.controlSize(.small) }
                            }
                        }
                    }
            }
        case .columns, .indexes, .relations:
            SQLGrid(pane.detail, onOpen: { ui.cell = SQLCellRef(grid: pane.detail, row: $0, column: $1, pane: nil) }, fontSize: fontSize)
                .overlay {
                    if pane.detail.rows.isEmpty, !pane.isLoading {
                        Text(pane.mode == .indexes ? "İndeks yok" : pane.mode == .relations ? "Yabancı anahtar yok" : "").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
        case .ddl:
            SQLEditor(text: .constant(pane.ddl), isEditable: false, fontSize: fontSize + 1)
                .overlay(alignment: .topTrailing) {
                    Button("Kopyala") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(pane.ddl, forType: .string)
                    }
                    .controlSize(.small).padding(10)
                }
        }
    }

    private var status: some View {
        HStack(spacing: 10) {
            if pane.mode == .data {
                let shown = pane.grid.rows.count { !$0.isNew }
                Group {
                    switch pane.total {
                    case .exact(let n): Text(shown == 0 ? "0 satır" : "\(SQLText.count(pane.offset + 1))–\(SQLText.count(pane.offset + shown)) / \(SQLText.count(n)) satır")
                    case .counting: Text(shown == 0 ? "0 satır" : "\(SQLText.count(pane.offset + 1))–\(SQLText.count(pane.offset + shown)) · sayılıyor…")
                    case .unknown: Text(shown == 0 ? "0 satır" : "\(SQLText.count(pane.offset + 1))–\(SQLText.count(pane.offset + shown)). satırlar")
                    }
                }
                .monospacedDigit()
                if !pane.grid.selection.isEmpty { Text("· \(pane.grid.selection.count) seçili") }
                if let t = pane.elapsed { Text("· \(sqlTime(t))") }
                if pane.isView { Text("· görünüm, salt okunur") }
                Spacer(minLength: 4)
                Picker("Sayfa", selection: $pane.limit) {
                    ForEach([100, 500, 1000, 5000], id: \.self) { Text("\(SQLText.count($0)) satır").tag($0) }
                }
                .labelsHidden().fixedSize().help("Sayfa başına satır").disabled(pane.grid.hasChanges)
                HStack(spacing: 0) {
                    IconButton("chevron.backward.to.line", "İlk sayfa", enabled: pane.canGoBack) { pane.firstPage() }
                    IconButton("chevron.backward", "Önceki sayfa", enabled: pane.canGoBack) { pane.page(-1) }
                    IconButton("chevron.forward", "Sonraki sayfa", enabled: pane.canGoForward) { pane.page(1) }
                    IconButton("chevron.forward.to.line", "Son sayfa", enabled: pane.canGoForward && pane.total != .counting && pane.total != .unknown) { pane.lastPage() }
                }
            } else {
                Text("\(pane.database).\(pane.table)\(pane.fields.isEmpty ? "" : " · \(pane.fields.count) sütun")")
                Spacer()
            }
        }
        .font(.system(size: 11)).foregroundStyle(.secondary).controlSize(.small)
        .padding(.horizontal, 10).frame(height: 30)
    }

    /// Hücreye ya da satıra sağ tık.
    private func menu(_ rows: IndexSet, _ column: Int?) -> NSMenu? {
        let grid = pane.grid, m = SQLMenu()
        let valid = rows.filteredIndexSet { grid.rows.indices.contains($0) }
        let row = valid.count == 1 ? valid.first : nil
        let copy: (String) -> Void = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString($0, forType: .string)
        }
        if let row, let column {
            let value = grid.rows[row].cells[column], c = grid.columns[column]
            m.add("Hücreyi Kopyala", "doc.on.doc") {
                switch value {
                case .null: copy("NULL")
                case .text(let s): copy(s)
                case .bytes(let d): copy("0x" + SQLValue.hex(d))
                }
            }
            m.add("Hücreyi Aç…", "arrow.up.left.and.arrow.down.right") { ui.cell = SQLCellRef(grid: grid, row: row, column: column, pane: pane.isView ? nil : pane) }
            if !pane.isView, !grid.rows[row].isDeleted {
                m.add("NULL Yap", "circle.slash", enabled: c.flags & 1 == 0 && !value.isNull) { grid.set(.null, row: row, column: column) }
                m.add("Boş Yazı Yap", "textformat", enabled: !c.isBinary && value != .text("")) { grid.set(.text(""), row: row, column: column) }
            }
            if !c.isBinary {
                m.line().sub("Bu Değere Göre Süz", "line.3.horizontal.decrease.circle") { sub in
                    if case .text(let s) = value {
                        sub.add("\(c.name) eşittir “\(s.prefix(30))”", "equal") { pane.filter(column: c.name, op: .equals, value: s) }
                        sub.add("\(c.name) eşit değil", "notequal") { pane.filter(column: c.name, op: .notEquals, value: s) }
                        sub.add("\(c.name) içerir", "text.magnifyingglass") { pane.filter(column: c.name, op: .contains, value: s) }
                        sub.add("\(c.name) bundan büyük", "greaterthan") { pane.filter(column: c.name, op: .greater, value: s) }
                        sub.add("\(c.name) bundan küçük", "lessthan") { pane.filter(column: c.name, op: .less, value: s) }
                    } else {
                        sub.add("\(c.name) boş (NULL)", "circle.slash") { pane.filter(column: c.name, op: .isNull, value: "") }
                        sub.add("\(c.name) boş değil", "circle") { pane.filter(column: c.name, op: .isNotNull, value: "") }
                    }
                }
            }
            m.line()
        }
        guard !valid.isEmpty else { return m.menu.items.isEmpty ? nil : m.menu }
        let n = valid.count
        m.add(n == 1 ? "Satırı Kopyala" : "\(n) Satırı Kopyala", "doc.on.doc") { copy(grid.tsv(valid)) }
        m.add("Başlıklarla Kopyala", "tablecells") { copy(grid.tsv(valid, header: true)) }
        m.add("INSERT Olarak Kopyala", "chevron.left.forwardslash.chevron.right") { copy(grid.inserts(valid, table: SQLText.id(pane.table), backslash: pane.session.usesBackslash)) }
        m.add(n == 1 ? "Satırı Dışa Aktar…" : "\(n) Satırı Dışa Aktar…", "square.and.arrow.up") { exportSelection() }
        if !pane.isView {
            m.line()
            m.add("Satır Ekle", "plus") { grid.addRow() }
            if let row { m.add("Satırı Çoğalt", "plus.square.on.square") { grid.addRow(copying: row) } }
            if valid.contains(where: { grid.rows[$0].isChanged }) { m.add("Değişikliği Geri Al", "arrow.uturn.backward") { grid.revert(valid) } }
            m.add(n == 1 ? "Satırı Sil" : "\(n) Satırı Sil", "trash") { grid.delete(valid) }
        }
        return m.menu
    }
}

private struct SQLFilterBar: View {
    @Bindable var pane: SQLTablePane

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach($pane.filters) { $f in
                HStack(spacing: 6) {
                    Toggle("Koşul açık", isOn: $f.isOn).labelsHidden().toggleStyle(.checkbox)
                    Picker("Sütun", selection: $f.column) { ForEach(pane.fields) { Text($0.name).tag($0.name) } }.labelsHidden().frame(width: 170, alignment: .leading)
                    Picker("İşlem", selection: $f.op) { ForEach(SQLFilter.Op.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 160, alignment: .leading)
                    if f.op.needsValue {
                        TextField("Değer", text: $f.value).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                            .onSubmit { f.isOn = true; pane.applyFilter() }
                            .onChange(of: f.value) { if !f.value.isEmpty { f.isOn = true } }
                    }
                    Button { pane.filters.removeAll { $0.id == f.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Koşulu kaldır")
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: 8) {
                Button { pane.filters.append(SQLFilter(column: pane.fields.first?.name ?? "")) } label: { Label("Koşul Ekle", systemImage: "plus") }
                if pane.filters.count > 1 {
                    Picker("Eşleşme", selection: $pane.matchesAny) {
                        Text("Hepsi uysun").tag(false)
                        Text("Biri uysun").tag(true)
                    }
                    .labelsHidden().fixedSize()
                }
                TextField("Ek koşul (SQL)", text: $pane.rawWhere, prompt: Text("Ek koşul (SQL): tutar > 100 AND durum = 'yeni'")).textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced)).onSubmit { pane.applyFilter() }
                Button("Temizle") { pane.clearFilter() }.disabled(pane.activeFilters == 0 && !pane.isFiltered)
                Button("Uygula") { pane.applyFilter() }.buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.small).autocorrectionDisabled()
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.quaternary.opacity(0.25))
    }
}

// MARK: Sorgu sekmesi

private struct SQLQueryView: View {
    @Bindable var pane: SQLQueryPane
    let fontSize: CGFloat
    @Environment(SQLUI.self) private var ui

    var body: some View {
        let session = pane.session
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if pane.isRunning {
                    Button { pane.stop() } label: { Label("Durdur", systemImage: "stop.fill") }.keyboardShortcut(".", modifiers: .command).help("Yürüyen sorguyu durdur (⌘.)")
                    if let started = pane.started {
                        TimelineView(.periodic(from: .now, by: 0.1)) { _ in Text(sqlTime(ContinuousClock.now - started)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary) }
                    }
                } else {
                    Button { pane.run() } label: { Label("Çalıştır", systemImage: "play.fill") }.keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
                        .help("Seçim varsa seçimi, yoksa bütün ifadeleri çalıştır (⌘↩)")
                    Button { pane.run(.current) } label: { Label("İmleçteki", systemImage: "text.cursor") }.help("Yalnızca imlecin bulunduğu ifadeyi çalıştır (⇧⌘↩)")
                }
                Picker("Veritabanı", selection: $pane.database) {
                    if pane.database.isEmpty { Text("Veritabanı seç").tag("") }
                    ForEach(session.databases) { Text($0.name).tag($0.name) }
                }
                .labelsHidden().frame(maxWidth: 200).help("Sorgunun çalışacağı veritabanı")
                Spacer(minLength: 4)
                Button(action: save) { Label(pane.savedID == nil ? "Kaydet" : pane.isDirty ? "Kaydet •" : "Kaydedildi", systemImage: "square.and.arrow.down.on.square") }
                    .help("Sorguyu bu sunucunun kayıtlı sorgularına ekle (⌘S)").disabled(pane.savedID != nil && !pane.isDirty)
            }
            .labelStyle(.titleAndIcon).controlSize(.small)
            .padding(.horizontal, 10).frame(height: 38)
            Divider()
            VSplitView {
                SQLEditor(text: $pane.text, words: words(session), onSelect: { pane.selectedText = $0; pane.cursor = $1 }, onRun: { pane.run($0) }, onSave: save, fontSize: fontSize + 1)
                    .frame(minHeight: 70, idealHeight: 200)
                    .background(Color(nsColor: .textBackgroundColor))
                results.frame(minHeight: 90, idealHeight: 360)
            }
        }
    }

    private func words(_ session: SQLSession) -> [String] {
        let d = session.database(pane.database)
        return (d?.tables ?? []).map(\.name) + (d?.words ?? []) + session.databases.map(\.name)
    }

    private func save() {
        if pane.savedID != nil { do { try pane.save() } catch { pane.session.notice = error.localizedDescription }; return }
        ui.prompt = SQLPrompt(title: "Sorguyu Kaydet", message: "Kayıtlı sorgular sol listede, bu sunucunun altında durur.", field: "", button: "Kaydet") { name in
            guard !name.isEmpty else { return }
            do { try pane.save(as: name) } catch { pane.session.notice = error.localizedDescription }
        }
    }

    @ViewBuilder private var results: some View {
        let grids = pane.results, shown = grids.first { $0.id == pane.shown }
        VStack(spacing: 0) {
            if pane.outputs.isEmpty {
                if pane.isRunning { ProgressView("Çalışıyor…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                    VStack(spacing: 6) {
                        Text("Sonuçlar burada görünür").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                        Text("⌘↩ çalıştırır; seçili metin varsa yalnızca o çalışır. ⇧⌘↩ imleçteki ifadeyi çalıştırır. Esc tablo ve sütun adlarını tamamlar. ⌘S kaydeder.")
                            .font(.system(size: 12)).foregroundStyle(.tertiary).multilineTextAlignment(.center).frame(maxWidth: 460)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                HStack(spacing: 2) {
                    ForEach(Array(grids.enumerated()), id: \.element.id) { i, o in
                        chip("Sonuç \(i + 1)", "tablecells", pane.shown == o.id) { pane.shown = o.id }
                    }
                    let failed = pane.outputs.contains(where: \.isError)
                    chip("Mesajlar (\(pane.outputs.count))", failed ? "exclamationmark.triangle.fill" : "text.bubble", shown == nil) { pane.shown = nil }
                    Spacer()
                    if pane.isRunning { ProgressView().controlSize(.small).padding(.trailing, 8) }
                }
                .padding(.horizontal, 6).frame(height: 32)
                Divider()
                if let shown, let grid = shown.grid {
                    SQLGrid(grid, onOpen: { ui.cell = SQLCellRef(grid: grid, row: $0, column: $1, pane: nil) }, menu: { rows, column in resultMenu(grid, rows, column) }, fontSize: fontSize)
                    Divider()
                    HStack(spacing: 10) {
                        Text("\(SQLText.count(grid.rows.count)) satır · \(sqlTime(shown.elapsed))").monospacedDigit()
                        if shown.isTruncated {
                            Label("Yalnızca ilk \(SQLText.count(SQLQueryPane.maxRows)) satır alındı; sorguya LIMIT ekleyebilirsin.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        Spacer()
                        Button("Dışa Aktar…") {
                            ui.export = SQLExportRequest(source: .rows(columns: grid.columns, rows: grid.rows.map(\.cells)), name: grid.columns.first?.table.isEmpty == false ? grid.columns[0].table : "sonuc",
                                                         title: "Sonucu dışa aktar")
                        }
                        .controlSize(.small)
                    }
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 30)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(pane.outputs) { o in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: o.isError ? "xmark.circle.fill" : "checkmark.circle.fill").foregroundStyle(o.isError ? .red : .green).font(.system(size: 12))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(o.message).font(.system(size: 12, weight: o.isError ? .medium : .regular)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                        if !o.statement.isEmpty {
                                            Text(String(o.statement.prefix(300)).replacing("\n", with: " ")).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    Text(sqlTime(o.elapsed)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                Divider()
                            }
                        }
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func chip(_ title: String, _ symbol: String, _ isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 11, weight: isOn ? .medium : .regular)).labelStyle(.titleAndIcon)
                .padding(.horizontal, 9).frame(height: 22)
                .background(.quaternary.opacity(isOn ? 1 : 0), in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func resultMenu(_ grid: SQLGridData, _ rows: IndexSet, _ column: Int?) -> NSMenu? {
        let m = SQLMenu(), valid = rows.filteredIndexSet { grid.rows.indices.contains($0) }
        let copy: (String) -> Void = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString($0, forType: .string)
        }
        if valid.count == 1, let row = valid.first, let column {
            let value = grid.rows[row].cells[column]
            m.add("Hücreyi Kopyala", "doc.on.doc") {
                switch value {
                case .null: copy("NULL")
                case .text(let s): copy(s)
                case .bytes(let d): copy("0x" + SQLValue.hex(d))
                }
            }
            m.add("Hücreyi Aç…", "arrow.up.left.and.arrow.down.right") { ui.cell = SQLCellRef(grid: grid, row: row, column: column, pane: nil) }
            m.line()
        }
        guard !valid.isEmpty else { return nil }
        m.add(valid.count == 1 ? "Satırı Kopyala" : "\(valid.count) Satırı Kopyala", "doc.on.doc") { copy(grid.tsv(valid)) }
        m.add("Başlıklarla Kopyala", "tablecells") { copy(grid.tsv(valid, header: true)) }
        m.add("Seçili Satırları Dışa Aktar…", "square.and.arrow.up") {
            ui.export = SQLExportRequest(source: .rows(columns: grid.columns, rows: valid.map { grid.rows[$0].cells }), name: "sonuc", title: "Seçili \(valid.count) satırı dışa aktar")
        }
        return m.menu
    }
}

// MARK: Pencereler

struct SQLTextSheet: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            SQLEditor(text: .constant(text), isEditable: false).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
            HStack {
                Button("Kopyala") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Spacer()
                Button("Kapat") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 640, height: 420)
    }
}

struct SQLJobSheet: View {
    let job: SQLJob
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(job.title).font(.headline)
            switch job.state {
            case .running:
                if let p = job.progress { ProgressView(value: min(max(p, 0), 1)) } else { ProgressView().progressViewStyle(.linear) }
                Text(job.detail.isEmpty ? "Hazırlanıyor…" : job.detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                HStack { Spacer(); Button("Durdur") { job.cancel() } }
            case .done(let summary):
                Label(summary, systemImage: "checkmark.circle.fill").foregroundStyle(.green).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                HStack {
                    if let file = job.file { Button("Finder'da Göster") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
                    Spacer()
                    Button("Kapat", action: close).keyboardShortcut(.defaultAction)
                }
            case .failed(let message):
                ScrollView { Label(message, systemImage: "xmark.circle.fill").foregroundStyle(.red).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 200)
                HStack { Spacer(); Button("Kapat", action: close).keyboardShortcut(.defaultAction) }
            }
        }
        .padding(20).frame(width: 460)
        .interactiveDismissDisabled(job.state == .running)
    }
}

struct SQLExportSheet: View {
    let request: SQLExportRequest
    let session: SQLSession
    @State private var options = SQLExportOptions()
    @Environment(\.dismiss) private var dismiss

    private var isDatabase: Bool { if case .database = request.source { true } else { false } }
    private var isTable: Bool { if case .table(_, _, let isView, _) = request.source { !isView } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(request.title).font(.headline).padding([.horizontal, .top], 20)
            Form {
                if isDatabase {
                    Section {
                        Toggle("Verileri de yaz", isOn: $options.data)
                    } footer: { Text("Bütün tabloların tanımı, verisi, görünümler, tetikleyiciler ve yordamlar tek bir .sql dosyasına yazılır. Aynı dosyayı “SQL Dosyası Çalıştır” ile başka bir veritabanına yükleyebilirsin.") }
                } else {
                    Section {
                        Picker("Biçim", selection: $options.format) { ForEach(SQLExportOptions.Format.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    }
                    switch options.format {
                    case .csv:
                        Section {
                            Picker("Ayırıcı", selection: $options.delimiter) {
                                Text("Virgül ( , )").tag(",")
                                Text("Noktalı virgül ( ; )").tag(";")
                                Text("Sekme").tag("\t")
                                Text("Dikey çizgi ( | )").tag("|")
                            }
                            Toggle("İlk satıra sütun adlarını yaz", isOn: $options.header)
                            Toggle("Excel için (Türkçe harfler doğru açılsın)", isOn: $options.excel)
                        } footer: { Text("Türkçe Excel noktalı virgül bekler. NULL değerler boş hücre olarak yazılır.") }
                    case .json:
                        Section {} footer: { Text("Her satır bir nesne olur: [{\"sütun\": değer, …}, …]. İkili veriler base64 olarak yazılır.") }
                    case .sql:
                        Section {
                            if isTable {
                                Toggle("Tablo tanımını da yaz (CREATE TABLE)", isOn: $options.structure)
                                Toggle("Önce var olan tabloyu sil (DROP TABLE)", isOn: $options.drop).disabled(!options.structure)
                            }
                        } footer: { Text("Satırlar INSERT ifadeleri olarak yazılır.") }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Dışa Aktar…", action: start).keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 480, height: isDatabase ? 300 : 400)
    }

    private func start() {
        var chosen = options
        if isDatabase { chosen.format = .sql }
        let o = chosen
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(request.name).\(o.format.rawValue)"
        panel.allowedContentTypes = [UTType(filenameExtension: o.format.rawValue) ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = request.name
        dismiss()
        switch request.source {
        case .database(let database):
            session.startJob("“\(database)” dışa aktarılıyor", database: database, file: url) { c, report in
                let r = try await SQLTransfer.exportDatabase(c, database: database, to: url, options: o, report: report)
                return "\(r.tables) tablo ve görünüm, \(SQLText.count(r.rows)) satır “\(url.lastPathComponent)” dosyasına yazıldı."
            }
        case .table(let database, let table, let isView, let clause):
            session.startJob("“\(table)” dışa aktarılıyor", database: database, file: url) { c, report in
                let n = try await SQLTransfer.exportTable(c, database: database, table: table, isView: isView, clause: clause, to: url, options: o, report: report)
                return "\(SQLText.count(n)) satır “\(url.lastPathComponent)” dosyasına yazıldı."
            }
        case .rows(let columns, let rows):
            session.startJob("Satırlar dışa aktarılıyor", file: url) { _, _ in
                let n = try await SQLTransfer.export(columns: columns, rows: rows, table: name, to: url, options: o)
                return "\(SQLText.count(n)) satır “\(url.lastPathComponent)” dosyasına yazıldı."
            }
        }
    }
}

struct SQLFileSheet: View {
    let request: SQLFileRequest
    let session: SQLSession
    @State private var stopsOnError = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SQL Dosyası Çalıştır").font(.headline)
            Text("“\(request.url.lastPathComponent)” dosyasındaki ifadeler sırayla “\(request.database)” veritabanında çalıştırılacak. Dosya tablo silen ya da veri değiştiren ifadeler içerebilir; işlem geri alınamaz.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Hata olursa dur", isOn: $stopsOnError)
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Çalıştır") {
                    let url = request.url, database = request.database, stops = stopsOnError
                    dismiss()
                    session.startJob("“\(url.lastPathComponent)” çalıştırılıyor", database: database, then: {
                        session.schemaChanged(in: database)
                        for p in session.panes where p.table?.database == database && p.table?.grid.hasChanges == false { p.table?.reload() }
                    }) { c, report in
                        let r = try await SQLTransfer.runFile(c, url: url, stopsOnError: stops, report: report)
                        var text = "\(SQLText.count(r.count)) ifade çalıştı."
                        if !r.errors.isEmpty { text += " \(r.errors.count) ifade hata verdi ve atlandı:\n" + r.errors.prefix(5).joined(separator: "\n") }
                        return text
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 480)
    }
}

struct SQLImportSheet: View {
    let request: SQLImportRequest
    let session: SQLSession
    @State private var preview: SQLImportPreview?
    @State private var problem: String?
    @State private var delimiter: UInt8 = UInt8(ascii: ",")
    @State private var hasHeader = true
    /// Tablo sütunu ← dosyadaki sütun; -1: atla.
    @State private var mapping: [String: Int] = [:]
    @State private var emptyIsNull = true
    @State private var replaces = false
    @Environment(\.dismiss) private var dismiss

    /// Dosya seçtirir, tablonun sütunlarını okur ve eşleştirme penceresini açar.
    static func choose(for table: String, in database: String, session: SQLSession, ui: SQLUI) {
        let panel = NSOpenPanel()
        panel.title = "İçe Aktarılacak Dosya"
        panel.message = "“\(table)” tablosuna eklenecek CSV ya da JSON dosyasını seç."
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .json, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let fields = try await session.run("SHOW COLUMNS FROM \(SQLText.id(database, table))").first?.strings("Field").compactMap(\.self) ?? []
                ui.importing = SQLImportRequest(database: database, table: table, url: url, fields: fields)
            } catch { session.notice = error.localizedDescription }
        }
    }

    private var sources: [String] {
        guard let p = preview else { return [] }
        return p.isJSON || hasHeader ? p.first : p.first.indices.map { "\($0 + 1). sütun" }
    }

    /// Eşleşmeyi gösteren ilk veri satırı.
    private var sample: [String?] {
        guard let p = preview else { return [] }
        return p.isJSON || hasHeader ? p.sample.first ?? [] : p.first.map(Optional.some)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("“\(request.table)” tablosuna içe aktar").font(.headline).padding([.horizontal, .top], 20)
            Text(request.url.lastPathComponent).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.top, 2)
            if let problem {
                ContentUnavailableView { Label("Dosya okunamadı", systemImage: "exclamationmark.triangle") } description: { Text(problem) }
            } else if preview == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    if preview?.isJSON == false {
                        Section {
                            Picker("Ayırıcı", selection: $delimiter) {
                                Text("Virgül ( , )").tag(UInt8(ascii: ","))
                                Text("Noktalı virgül ( ; )").tag(UInt8(ascii: ";"))
                                Text("Sekme").tag(UInt8(9))
                                Text("Dikey çizgi ( | )").tag(UInt8(ascii: "|"))
                            }
                            Toggle("İlk satır sütun adları", isOn: $hasHeader)
                        }
                    }
                    Section("Sütun eşleştirme") {
                        ForEach(request.fields, id: \.self) { field in
                            let chosen = mapping[field] ?? -1
                            Picker(selection: Binding(get: { chosen }, set: { mapping[field] = $0 })) {
                                Text("— atla —").tag(-1)
                                ForEach(Array(sources.enumerated()), id: \.offset) { i, name in Text(name.isEmpty ? "\(i + 1). sütun" : name).tag(i) }
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(field)
                                    if chosen >= 0, chosen < sample.count {
                                        Text(sample[chosen].map { String($0.prefix(40)) } ?? "boş").font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                    Section {
                        Toggle("Boş hücreleri NULL yaz", isOn: $emptyIsNull)
                        Toggle("Önce tablodaki bütün satırları sil", isOn: $replaces)
                    } footer: { Text("Satırlar tek işlemde eklenir: biri hata verirse hiçbiri eklenmez, tablo olduğu gibi kalır.") }
                }
                .formStyle(.grouped)
            }
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("İçe Aktar", action: start).keyboardShortcut(.defaultAction).disabled(preview == nil || !mapping.values.contains { $0 >= 0 })
            }
            .padding(20)
        }
        .frame(width: 520, height: 600)
        .task { await load(nil) }
        .onChange(of: delimiter) { if preview?.delimiter != delimiter { Task { await load(delimiter) } } }
        .onChange(of: hasHeader) { match() }
    }

    private func load(_ forced: UInt8?) async {
        do {
            let p = try await SQLTransfer.preview(request.url, delimiter: forced)
            preview = p
            delimiter = p.delimiter
            problem = nil
            match()
        } catch { problem = error.localizedDescription }
    }

    /// Adı tutan sütunları eşler; başlık yoksa sırayla.
    private func match() {
        guard let p = preview else { return }
        var new: [String: Int] = [:]
        // "E-Posta", "e_posta" ve "eposta" aynı sayılır.
        func key(_ s: String) -> String { PaletteSearch.fold(s).filter { $0.isLetter || $0.isNumber } }
        let names = p.first.map(key)
        for (i, field) in request.fields.enumerated() {
            if p.isJSON || hasHeader { new[field] = names.firstIndex(of: key(field)) ?? -1 } else { new[field] = i < p.first.count ? i : -1 }
        }
        mapping = new
    }

    private func start() {
        guard let p = preview else { return }
        let plan = SQLImportPlan(url: request.url, isJSON: p.isJSON, delimiter: delimiter, hasHeader: hasHeader, mapping: mapping.filter { $0.value >= 0 },
                                 emptyIsNull: emptyIsNull, replaces: replaces)
        let database = request.database, table = request.table, name = SQLText.id(database, table)
        dismiss()
        session.startJob("“\(table)” tablosuna içe aktarılıyor", database: database, then: {
            for pane in session.panes where pane.table?.database == database && pane.table?.table == table && pane.table?.grid.hasChanges == false { pane.table?.reload() }
        }) { c, report in
            let n = try await SQLTransfer.importRows(c, table: name, plan: plan, report: report)
            return "\(SQLText.count(n)) satır “\(table)” tablosuna eklendi."
        }
    }
}
