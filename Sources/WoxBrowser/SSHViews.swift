import SwiftUI

/// Araç çubuğundaki terminal simgesi: profilin sunucularını listeler, tıklayınca bağlanır.
struct SSHButton: View {
    @Environment(Browser.self) private var browser
    @State private var isOpen = false

    var body: some View {
        IconButton("terminal", "SSH sunucuları", selected: isOpen || browser.panel == .terminal || browser.active.internalPage == .ssh) { isOpen.toggle() }
            .overlay(alignment: .topTrailing) {
                if browser.liveTerminals > 0 { Circle().fill(.green).frame(width: 7, height: 7).padding(3).allowsHitTesting(false) }
            }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { SSHQuickList(browser: browser) { isOpen = false } }
    }
}

struct SSHQuickList: View {
    let browser: Browser
    let close: () -> Void

    var body: some View {
        let items = browser.ssh.items
        VStack(spacing: 0) {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "terminal").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text("Henüz sunucu yok").font(.system(size: 14, weight: .medium))
                    Text("Bir kez ekle, sonra buradan tek tıkla bağlan.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 26)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(items) { s in
                            SSHQuickRow(server: s, isLive: browser.isConnected(s)) { close(); browser.connect(to: s) }
                                .contextMenu {
                                    SSHPlaceButtons(server: s, browser: browser, before: close)
                                    Button("Yeni Oturum Aç") { close(); browser.connect(to: s, another: true) }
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
                Button("Sunucu Ekle…") { edit(SSHServer()) }
                Spacer()
                Button("Tümünü Göster") { close(); browser.show(.ssh) }
            }
            .buttonStyle(.plain).foregroundStyle(.tint).padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 320)
    }

    private func edit(_ s: SSHServer) {
        close()
        browser.show(.ssh)
        // Liste kapanırken açılan pencere kayboluyor.
        DispatchQueue.main.async { browser.editingServer = s }
    }
}

extension Browser {
    func isConnected(_ s: SSHServer) -> Bool { (tabs + [sideTerminal].compactMap(\.self)).contains { $0.terminal?.server.id == s.id && $0.terminal?.state == .connected } }
}

/// Bu seferlik nerede açılacağını seçtirir; varsayılanı ayarlardadır.
private struct SSHPlaceButtons: View {
    let server: SSHServer
    let browser: Browser
    var before: () -> Void = {}

    var body: some View {
        Button("Yan Panelde Aç") { before(); browser.connect(to: server, in: .panel) }
        Button("Sekmede Aç") { before(); browser.connect(to: server, in: .tab) }
    }
}

/// Sayfanın yanındaki terminal.
struct TerminalPanel: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                let session = browser.sideTerminal?.terminal
                Circle().fill(session?.state == .connected ? .green : .secondary).frame(width: 7, height: 7).padding(.horizontal, 6)
                Text(session?.server.displayName ?? "SSH").font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                IconButton("arrow.up.left.and.arrow.down.right", "Sekmede aç") { browser.moveSideTerminalToTab() }
                IconButton("minus", "Bağlantıyı kesmeden gizle") { browser.panel = nil }
                IconButton("xmark", "Bağlantıyı kapat") { browser.closeSideTerminal() }
            }
            .padding(.horizontal, 8).frame(height: 40)
            Divider()
            if let tab = browser.sideTerminal, let id = InternalPage.sshID(tab.url) { TerminalPage(tab: tab, serverID: id).id(tab.id) }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct SSHQuickRow: View {
    let server: SSHServer
    let isLive: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ServerIcon(size: 30, isLive: isLive)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.displayName).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(server.address).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if hovering { Text(isLive ? "Geç" : "Bağlan").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 8).frame(height: 48)
            .background(.quaternary.opacity(hovering ? 1 : 0), in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct ServerIcon: View {
    let size: CGFloat
    let isLive: Bool

    var body: some View {
        Image(systemName: "server.rack").font(.system(size: size * 0.45, weight: .medium)).foregroundStyle(.tint)
            .frame(width: size, height: size)
            .background(.tint.opacity(0.14), in: .rect(cornerRadius: size * 0.28))
            .overlay(alignment: .bottomTrailing) {
                if isLive { Circle().fill(.green).frame(width: size * 0.28, height: size * 0.28).offset(x: 2, y: 2).accessibilityLabel("Bağlı") }
            }
    }
}

/// `wox://ssh`
struct SSHPage: View {
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager
    @State private var query = ""
    @State private var deleting: SSHServer?

    var body: some View {
        @Bindable var browser = browser
        let store = browser.ssh, q = PaletteSearch.fold(query)
        let items = store.items.filter { q.isEmpty || PaletteSearch.fold("\($0.name) \($0.address)").contains(q) }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                PageSearchField(prompt: "Sunucularda ara", text: $query)
                Button("Sunucu Ekle…") { browser.editingServer = SSHServer() }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.bottom, 20)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 14)], spacing: 14) {
                    ForEach(items) { s in
                        ServerCard(server: s, isLive: browser.isConnected(s), connect: { browser.connect(to: s) }, another: { browser.connect(to: s, another: true) },
                                   edit: { browser.editingServer = s }, delete: { deleting = s })
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 2)
            }
            .overlay {
                if store.items.isEmpty {
                    ContentUnavailableView {
                        Label("Sunucu yok", systemImage: "terminal")
                    } description: {
                        Text("Eklediğin sunucular bu profilde durur; her profilin listesi ayrıdır.")
                    } actions: { Button("Sunucu Ekle…") { browser.editingServer = SSHServer() }.buttonStyle(.borderedProminent) }
                } else if items.isEmpty { ContentUnavailableView.search(text: query) }
            }
            if browser.isTemporary {
                Text("Geçici pencerede eklediğin sunucular pencere kapanınca silinir.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 12)
            }
        }
        .sheet(item: $browser.editingServer) { ServerEditor(server: $0, store: store) }
        .alert("Sunucu silinsin mi?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { s in
            Button("Sil", role: .destructive) { do { try store.delete(s.id) } catch { browser.message = error.localizedDescription } }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text("“\($0.displayName)” ve kayıtlı şifresi listeden silinecek. Sunucunun kendisine bir şey olmaz.") }
    }
}

private struct ServerCard: View {
    @Environment(Browser.self) private var browser
    let server: SSHServer
    let isLive: Bool
    let connect: () -> Void, another: () -> Void, edit: () -> Void, delete: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: connect) {
            HStack(spacing: 14) {
                ServerIcon(size: 42, isLive: isLive)
                VStack(alignment: .leading, spacing: 4) {
                    Text(server.displayName).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(server.address).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Label(server.method == .key ? (server.keyPath as NSString).lastPathComponent : server.secret == nil ? "Şifre bağlanırken sorulur" : "Şifre kayıtlı",
                          systemImage: server.method == .key ? "key" : "lock")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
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
        SSHPlaceButtons(server: server, browser: browser)
        if isLive { Button("Yeni Oturum Aç", action: another) }
        Button("Düzenle…", action: edit)
        Divider()
        Button("Sil…", role: .destructive, action: delete)
    }
}

struct ServerEditor: View {
    @State private var server: SSHServer
    let store: SSHStore
    private let isNew: Bool
    @State private var port: String
    @State private var secret = ""
    @State private var forgets = false
    @State private var problem: String?
    @State private var isExposed = false
    @Environment(\.dismiss) private var dismiss

    init(server: SSHServer, store: SSHStore) {
        _server = State(initialValue: server)
        _port = State(initialValue: "\(server.port)")
        _isExposed = State(initialValue: server.keyIsExposed)
        self.store = store
        isNew = store.item(server.id) == nil
    }

    private var hasSecret: Bool { !forgets && server.secret != nil && store.item(server.id)?.method == server.method }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isNew ? "Sunucu Ekle" : "Sunucuyu Düzenle").font(.headline).padding([.horizontal, .top], 20)
            Form {
                Section {
                    TextField("Ad", text: $server.name, prompt: Text("Canlı sunucu"))
                    TextField("IP ya da sunucu adı", text: $server.host, prompt: Text("203.0.113.10"))
                    TextField("Port", text: $port, prompt: Text("22"))
                    TextField("Kullanıcı adı", text: $server.user, prompt: Text("root"))
                }
                Section {
                    Picker("Giriş yöntemi", selection: $server.method) {
                        Text("Şifre").tag(SSHServer.Method.password)
                        Text("Özel anahtar").tag(SSHServer.Method.key)
                    }
                    .pickerStyle(.segmented)
                    if server.method == .key {
                        LabeledContent("Anahtar dosyası") {
                            HStack {
                                TextField("", text: $server.keyPath, prompt: Text("~/.ssh/id_ed25519")).labelsHidden().accessibilityLabel("Anahtar dosyasının yolu")
                                Button("Seç…", action: chooseKey)
                            }
                        }
                        if isExposed {
                            HStack {
                                Text("Bu dosyayı başka kullanıcılar da okuyabiliyor; ssh bu haliyle kabul etmez.").font(.callout).foregroundStyle(.orange)
                                Spacer()
                                Button("İzinleri Düzelt", action: protectKey)
                            }
                        }
                    }
                    SecureField(server.method == .key ? "Anahtarın parolası" : "Şifre", text: $secret,
                                prompt: Text(hasSecret ? "Kayıtlı; değiştirmek için yaz" : server.method == .key ? "Varsa" : "Boşsa bağlanırken sorulur"))
                    if hasSecret { Button(server.method == .key ? "Kayıtlı Parolayı Sil" : "Kayıtlı Şifreyi Sil") { forgets = true } }
                }
                Section {
                    TextField("Başlangıç komutu", text: $server.startup, prompt: Text("cd /var/www && ls"))
                } footer: { Text("İsteğe bağlı. Bağlanınca terminale yazılıp çalıştırılır.") }
            }
            .formStyle(.grouped)
            .autocorrectionDisabled()
            if let problem { Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20) }
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Kaydet", action: save).keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 500, height: 560)
        .onChange(of: server.keyPath) { isExposed = server.keyIsExposed }
        .onChange(of: server.method) { secret = ""; isExposed = server.keyIsExposed }
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.title = "Özel Anahtar Seç"
        panel.message = "Özel anahtar dosyanı seç (örneğin id_ed25519 ya da .pem)."
        panel.prompt = "Seç"
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        let folder = URL.homeDirectory.appending(path: ".ssh")
        if FileManager.default.fileExists(atPath: folder.path) { panel.directoryURL = folder }
        if panel.runModal() == .OK, let url = panel.url { server.keyPath = (url.path as NSString).abbreviatingWithTildeInPath }
    }

    private func protectKey() {
        do { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: SSHServer.expand(server.keyPath)) } catch { problem = error.localizedDescription }
        isExposed = server.keyIsExposed
    }

    private func save() {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var s = server
        s.name = clean(s.name); s.host = clean(s.host); s.user = clean(s.user); s.keyPath = clean(s.keyPath); s.startup = clean(s.startup)
        s.port = clean(port).isEmpty ? 22 : Int(clean(port)) ?? 0
        if let p = s.problem { problem = p; return }
        Task {
            do {
                try await store.save(s, secret: !secret.isEmpty ? .set(secret) : forgets ? .remove : .keep)
                dismiss()
            } catch PasswordProblem.cancelled { problem = "Adres değiştiği için kayıtlı şifrenin kilidini açmak gerekiyor."
            } catch { problem = error.localizedDescription }
        }
    }
}

/// Bir SSH sekmesinin içeriği.
struct TerminalPage: View {
    let tab: Tab
    let serverID: SSHServer.ID
    @Environment(Browser.self) private var browser

    var body: some View {
        ZStack {
            Color(nsColor: TerminalView.background)
            if let session = tab.terminal {
                TerminalHost(view: session.view, fontSize: 13 * browser.zoom(for: tab.url))
                overlay(session)
            } else {
                ContentUnavailableView {
                    Label("Bu sunucu silinmiş", systemImage: "terminal")
                } actions: { Button("Sunucuları Göster") { browser.show(.ssh) } }
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { tab.openTerminal() }
    }

    @ViewBuilder private func overlay(_ session: SSHSession) -> some View {
        if let q = session.question {
            SSHQuestionCard(question: q, server: session.server) { session.answer($0) }.id(q.id)
        } else {
            switch session.state {
            case .idle:
                OverlayCard {
                    ServerIcon(size: 48, isLive: false)
                    Text(session.server.displayName).font(.system(size: 17, weight: .semibold))
                    Text(session.server.address).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    Button("Bağlan") { session.start() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            case .connecting:
                VStack { Spacer(); OverlayBar { ProgressView().controlSize(.small); Text("\(session.server.displayName) sunucusuna bağlanılıyor…"); Button("Vazgeç") { session.end() } } }
            case .connected: EmptyView()
            case .ended(let message):
                VStack {
                    Spacer()
                    OverlayBar {
                        Image(systemName: message == nil ? "bolt.slash" : "exclamationmark.triangle.fill").foregroundStyle(message == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        Text(message ?? "Bağlantı kapandı.").fixedSize(horizontal: false, vertical: true)
                        if browser.ssh.item(serverID) != nil {
                            Button("Düzenle…") { browser.show(.ssh); DispatchQueue.main.async { browser.editingServer = browser.ssh.item(serverID) } }
                            Button("Yeniden Bağlan") { session.restart() }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }
    }
}

struct OverlayBar<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 12) { content }
            .font(.system(size: 13))
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
            .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
            .padding(18)
    }
}

struct OverlayCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 14) { content }
            .padding(24).frame(width: 400)
            .background(.regularMaterial, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary) }
            .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
    }
}

/// Sunucunun kimliğini onaylatır, şifre ya da doğrulama kodu ister.
struct SSHQuestionCard: View {
    let question: SSHSession.Question
    let server: SSHServer
    let answer: (String?) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        OverlayCard {
            if case .newHost(let print) = question.kind {
                Image(systemName: "checkmark.shield").font(.system(size: 30)).foregroundStyle(.tint)
                Text("Bu sunucuya ilk kez bağlanıyorsun").font(.system(size: 16, weight: .semibold))
                Text("\(server.host) gerçekten senin sunucun mu? Barındırma panelinde parmak izi yazıyorsa aşağıdakiyle karşılaştır.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Text(print.isEmpty ? question.text : print).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).multilineTextAlignment(.center)
                HStack {
                    Button("Vazgeç") { answer(nil) }.keyboardShortcut(.cancelAction)
                    Button("Güven ve Bağlan") { answer("yes") }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            } else {
                Image(systemName: "lock").font(.system(size: 28)).foregroundStyle(.tint)
                Text(server.displayName).font(.system(size: 16, weight: .semibold))
                if question.isRetry { Text("Şifre kabul edilmedi, yeniden dene.").font(.system(size: 13)).foregroundStyle(.orange) }
                Text(question.text).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Group {
                    if question.kind == .visible { TextField("Yanıt", text: $text) } else { SecureField("Şifre", text: $text) }
                }
                .textFieldStyle(.roundedBorder).focused($focused).onSubmit { answer(text) }
                HStack {
                    Button("Vazgeç") { answer(nil) }.keyboardShortcut(.cancelAction)
                    Button("Devam") { answer(text) }.buttonStyle(.borderedProminent).disabled(text.isEmpty)
                }
            }
        }
        .onAppear { focused = true }
    }
}

private struct TerminalHost: NSViewRepresentable {
    let view: TerminalView
    let fontSize: CGFloat

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ holder: NSView, context: Context) {
        view.fontSize = fontSize
        guard view.superview !== holder else { return }
        holder.subviews.forEach { $0.removeFromSuperview() }
        view.frame = holder.bounds
        view.autoresizingMask = [.width, .height]
        holder.addSubview(view)
        DispatchQueue.main.async { [weak view] in
            guard let view, let window = view.window, !(window.firstResponder is NSText) else { return }
            window.makeFirstResponder(view)
        }
    }
}
