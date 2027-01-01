import SwiftUI

/// Araç çubuğundaki veritabanı simgesi: profilin sunucularını listeler, tıklayınca bağlanır.
struct SQLButton: View {
    @Environment(Browser.self) private var browser
    @State private var isOpen = false

    var body: some View {
        IconButton("cylinder.split.1x2", "Veritabanı sunucuları", selected: isOpen || browser.active.internalPage == .sql) { isOpen.toggle() }
            .overlay(alignment: .topTrailing) {
                if browser.liveDatabases > 0 { Circle().fill(.green).frame(width: 7, height: 7).padding(3).allowsHitTesting(false) }
            }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { SQLQuickList(browser: browser) { isOpen = false } }
    }
}

struct SQLQuickList: View {
    let browser: Browser
    let close: () -> Void

    var body: some View {
        let items = browser.sql.items
        VStack(spacing: 0) {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "cylinder.split.1x2").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text("Henüz veritabanı sunucusu yok").font(.system(size: 14, weight: .medium))
                    Text("MySQL ya da MariaDB sunucunu bir kez ekle, sonra buradan tek tıkla aç.").font(.system(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 20)
                }
                .padding(.vertical, 26)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(items) { s in
                            SQLQuickRow(server: s, isLive: browser.isConnected(s)) { close(); browser.connect(to: s) }
                                .contextMenu {
                                    Button("Yeni Sekmede Aç") { close(); browser.connect(to: s, another: true) }
                                    Button("Düzenle…") { edit(s) }
                                }
                        }
                    }
                    .padding(6)
                }
                .frame(height: min(340, CGFloat(items.count) * 50 + 12))
            }
            Divider()
            HStack {
                Button("Sunucu Ekle…") { edit(SQLServer()) }
                Spacer()
                Button("Tümünü Göster") { close(); browser.show(.sql) }
            }
            .buttonStyle(.plain).foregroundStyle(.tint).padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 320)
    }

    private func edit(_ s: SQLServer) {
        close()
        browser.show(.sql)
        // Liste kapanırken açılan pencere kayboluyor.
        DispatchQueue.main.async { browser.editingDatabase = s }
    }
}

extension Browser {
    func isConnected(_ s: SQLServer) -> Bool { tabs.contains { $0.database?.server.id == s.id && $0.database?.state == .connected } }
    var liveDatabases: Int { tabs.count { $0.database?.state == .connected } }
}

private struct SQLQuickRow: View {
    let server: SQLServer
    let isLive: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                DatabaseIcon(size: 30, isLive: isLive)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.displayName).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(server.address).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if hovering { Text(isLive ? "Geç" : "Aç").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 8).frame(height: 48)
            .background(.quaternary.opacity(hovering ? 1 : 0), in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct DatabaseIcon: View {
    let size: CGFloat
    let isLive: Bool

    var body: some View {
        Image(systemName: "cylinder.split.1x2").font(.system(size: size * 0.45, weight: .medium)).foregroundStyle(.tint)
            .frame(width: size, height: size)
            .background(.tint.opacity(0.14), in: .rect(cornerRadius: size * 0.28))
            .overlay(alignment: .bottomTrailing) {
                if isLive { Circle().fill(.green).frame(width: size * 0.28, height: size * 0.28).offset(x: 2, y: 2).accessibilityLabel("Bağlı") }
            }
    }
}

/// `wox://sql`
struct SQLPage: View {
    @Environment(Browser.self) private var browser
    @State private var query = ""
    @State private var deleting: SQLServer?

    var body: some View {
        @Bindable var browser = browser
        let store = browser.sql, q = PaletteSearch.fold(query)
        let items = store.items.filter { q.isEmpty || PaletteSearch.fold("\($0.name) \($0.address) \($0.database)").contains(q) }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                PageSearchField(prompt: "Sunucularda ara", text: $query)
                Button("Sunucu Ekle…") { browser.editingDatabase = SQLServer() }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.bottom, 20)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 14)], spacing: 14) {
                    ForEach(items) { s in
                        SQLServerCard(server: s, tunnel: s.tunnel.flatMap(browser.ssh.item), isLive: browser.isConnected(s), connect: { browser.connect(to: s) },
                                      another: { browser.connect(to: s, another: true) }, edit: { browser.editingDatabase = s }, delete: { deleting = s })
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 2)
            }
            .overlay {
                if store.items.isEmpty {
                    ContentUnavailableView {
                        Label("Veritabanı sunucusu yok", systemImage: "cylinder.split.1x2")
                    } description: {
                        Text("MySQL ve MariaDB sunucularını ekle; tablolarını gör, süz, düzenle, sorgu yaz, içe ve dışa aktar. Her profilin listesi ayrıdır.")
                    } actions: { Button("Sunucu Ekle…") { browser.editingDatabase = SQLServer() }.buttonStyle(.borderedProminent) }
                } else if items.isEmpty { ContentUnavailableView.search(text: query) }
            }
            if browser.isTemporary {
                Text("Geçici pencerede eklediğin sunucular pencere kapanınca silinir.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 12)
            }
        }
        .sheet(item: $browser.editingDatabase) { SQLServerEditor(server: $0, store: store, ssh: browser.ssh) }
        .alert("Sunucu silinsin mi?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { s in
            Button("Sil", role: .destructive) { do { try store.delete(s.id) } catch { browser.message = error.localizedDescription } }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("“\($0.displayName)”, kayıtlı şifresi ve kayıtlı sorguları listeden silinecek. Veritabanının kendisine bir şey olmaz.") }
    }
}

private struct SQLServerCard: View {
    let server: SQLServer
    let tunnel: SSHServer?
    let isLive: Bool
    let connect: () -> Void, another: () -> Void, edit: () -> Void, delete: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: connect) {
            HStack(spacing: 14) {
                DatabaseIcon(size: 42, isLive: isLive)
                VStack(alignment: .leading, spacing: 4) {
                    Text(server.displayName).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(server.address).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if let tunnel { Label("SSH: \(tunnel.displayName)", systemImage: "terminal").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                    else {
                        Label(server.secret == nil ? "Şifre kayıtlı değil" : "Şifre kayıtlı", systemImage: "lock").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 28)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(hovering ? 0.9 : 0.5), in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Menu {
                actions
            } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(.circle) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).padding(8)
                .accessibilityLabel("\(server.displayName) seçenekleri")
        }
        .onHover { hovering = $0 }
        .contextMenu { actions }
        .help(isLive ? "Açık bağlantıya geç" : "Bağlan")
    }

    @ViewBuilder private var actions: some View {
        Button(isLive ? "Açık Bağlantıya Geç" : "Bağlan", action: connect)
        Button("Yeni Sekmede Aç", action: another)
        Button("Düzenle…", action: edit)
        Divider()
        Button("Sil…", role: .destructive, action: delete)
    }
}

struct SQLServerEditor: View {
    @State private var server: SQLServer
    let store: SQLStore
    let ssh: SSHStore
    private let isNew: Bool
    @State private var port: String
    @State private var secret = ""
    @State private var forgets = false
    @State private var problem: String?
    /// Bağlantı sınaması.
    @State private var trial: SQLSession?
    @State private var trialResult: String?
    @Environment(\.dismiss) private var dismiss

    init(server: SQLServer, store: SQLStore, ssh: SSHStore) {
        _server = State(initialValue: server)
        _port = State(initialValue: "\(server.port)")
        self.store = store
        self.ssh = ssh
        isNew = store.item(server.id) == nil
    }

    private var hasSecret: Bool { !forgets && server.secret != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isNew ? "Veritabanı Sunucusu Ekle" : "Sunucuyu Düzenle").font(.headline).padding([.horizontal, .top], 20)
            Form {
                Section {
                    TextField("Ad", text: $server.name, prompt: Text("Canlı veritabanı"))
                    TextField(server.tunnel == nil ? "IP ya da sunucu adı" : "Adres (SSH sunucusundan)", text: $server.host, prompt: Text(server.tunnel == nil ? "203.0.113.10" : "127.0.0.1"))
                    TextField("Port", text: $port, prompt: Text("3306"))
                }
                Section {
                    TextField("Kullanıcı adı", text: $server.user, prompt: Text("root"))
                    SecureField("Şifre", text: $secret, prompt: Text(hasSecret ? "Kayıtlı; değiştirmek için yaz" : "Boşsa bağlanırken sorulur"))
                    if hasSecret { Button("Kayıtlı Şifreyi Sil") { forgets = true } }
                    TextField("Veritabanı", text: $server.database, prompt: Text("İsteğe bağlı"))
                }
                Section {
                    Picker("SSH tüneli", selection: $server.tunnel) {
                        Text("Yok, doğrudan bağlan").tag(SSHServer.ID?.none)
                        ForEach(ssh.items) { Text($0.displayName).tag(SSHServer.ID?.some($0.id)) }
                    }
                    Picker("Şifreleme (TLS)", selection: $server.tls) {
                        Text("Varsa kullan").tag(SQLTarget.TLS.preferred)
                        Text("Zorunlu").tag(SQLTarget.TLS.required)
                        Text("Zorunlu, sertifikayı da doğrula").tag(SQLTarget.TLS.verified)
                        Text("Kapalı").tag(SQLTarget.TLS.off)
                    }
                } footer: {
                    Text(server.tunnel == nil
                         ? (ssh.items.isEmpty ? "Veritabanı yalnızca sunucunun içinden erişilebiliyorsa önce SSH sunucusunu ekle, sonra burada tünel olarak seç."
                                              : "Veritabanı yalnızca sunucunun içinden erişilebiliyorsa SSH tüneli seç.")
                         : "Bağlantı seçtiğin SSH sunucusu üzerinden kurulur. Adres, o sunucudan bakınca veritabanının adresidir; çoğunlukla 127.0.0.1.")
                }
            }
            .formStyle(.grouped)
            .autocorrectionDisabled()
            if let problem { Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20) }
            else if let trial { trialStatus(trial).padding(.horizontal, 20) }
            HStack {
                Button("Bağlantıyı Sına", action: test).disabled(trial?.isLive == true)
                Spacer()
                Button("Vazgeç", role: .cancel) { trial?.end(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Kaydet", action: save).keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 520, height: 620)
        .overlay {
            if let q = trial?.tunnel?.question, let hop = trial?.tunnel?.server {
                ZStack {
                    Color.black.opacity(0.25)
                    SSHQuestionCard(question: q, server: hop) { trial?.tunnel?.answer($0) }.id(q.id)
                }
            }
        }
        .onDisappear { trial?.end() }
    }

    @ViewBuilder private func trialStatus(_ t: SQLSession) -> some View {
        switch t.state {
        case .connecting(let text): HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text).font(.callout).foregroundStyle(.secondary) }
        case .connected: Label("Bağlandı · \(t.product)\(t.isSecure ? " · şifreli" : " · şifresiz")", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green)
        case .password: Label("Sunucu kullanıcı adını ya da şifreyi kabul etmedi.", systemImage: "xmark.circle.fill").font(.callout).foregroundStyle(.red)
        case .ended(let message):
            if let message { Label(message, systemImage: "xmark.circle.fill").font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        case .idle: EmptyView()
        }
    }

    private func cleaned() -> SQLServer {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var s = server
        s.name = clean(s.name); s.host = clean(s.host); s.user = clean(s.user); s.database = clean(s.database)
        s.port = clean(port).isEmpty ? 3306 : Int(clean(port)) ?? 0
        return s
    }

    /// Yazılan (ya da kayıtlı) bilgilerle kaydetmeden bağlanmayı dener.
    private func test() {
        let s = cleaned()
        problem = s.problem
        trial?.end()
        trial = nil
        guard problem == nil else { return }
        Task {
            do {
                // Kayıtlı şifre eski adrese mühürlü olabilir; onunla açılır.
                var password = secret
                if password.isEmpty, !forgets, let old = store.item(s.id) { password = try await store.secret(of: old) ?? "" }
                let session = SQLSession(server: s, store: store, ssh: ssh)
                session.isDraft = true
                trial = session
                session.start(password: password)
            } catch { problem = error.localizedDescription }
        }
    }

    private func save() {
        let s = cleaned()
        if let p = s.problem { problem = p; return }
        Task {
            do {
                try await store.save(s, secret: !secret.isEmpty ? .set(secret) : forgets ? .remove : .keep)
                trial?.end()
                dismiss()
            } catch PasswordProblem.cancelled { problem = "Adres değiştiği için kayıtlı şifrenin kilidini açmak gerekiyor."
            } catch { problem = error.localizedDescription }
        }
    }
}
