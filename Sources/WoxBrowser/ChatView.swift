import SwiftUI

/// Sayfayı ve sağında açılan paneli (Claude, görsel, hız testi, SSH, sayfa hızı) yan yana yerleştirir.
struct ChatSplit<Page: View>: View {
    @ViewBuilder let page: Page
    @Environment(Browser.self) private var browser
    /// Sürüklenirken; bırakınca ayarlara yazılır.
    @State private var dragged: CGFloat?

    static func width(_ wanted: CGFloat, in total: CGFloat) -> CGFloat { max(280, min(wanted, total - 240, 900)) }

    var body: some View {
        GeometryReader { g in
            let isWide = browser.panel == .terminal || browser.panel == .pageSpeed
            let width = Self.width(dragged ?? (isWide ? browser.settings.values.widePanelWidth : browser.settings.values.chatWidth), in: g.size.width)
            HStack(spacing: 0) {
                page
                if let panel = browser.panel {
                    Divider()
                        .overlay {
                            SplitHandle(onMove: { dragged = Self.width(width - $0, in: g.size.width) }, onEnd: {
                                if let dragged { if isWide { browser.settings.values.widePanelWidth = dragged } else { browser.settings.values.chatWidth = dragged } }
                                dragged = nil
                            })
                            .frame(width: 9)
                        }
                        .zIndex(1)
                    Group {
                        switch panel {
                        case .chat: ChatPanel()
                        case .images: ImagePanel()
                        case .speed: SpeedPanel()
                        case .terminal: TerminalPanel()
                        case .pageSpeed: PageSpeedPanel()
                        }
                    }
                    .frame(width: width)
                }
            }
        }
    }
}

/// Bölmeyi sürükleyen dikey şerit. Web sayfası fareyi SwiftUI'den önce aldığı için AppKit ile yapıldı.
struct SplitHandle: NSViewRepresentable {
    /// Farenin son olaydan bu yana sağa gittiği mesafe.
    let onMove: (CGFloat) -> Void
    let onEnd: () -> Void

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ v: Handle, context: Context) {
        v.onMove = onMove
        v.onEnd = onEnd
    }

    final class Handle: NSView {
        var onMove: (CGFloat) -> Void = { _ in }
        var onEnd: () -> Void = {}
        private var last: CGFloat?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .columnResize) }
        override func mouseDown(with e: NSEvent) { last = e.locationInWindow.x }
        override func mouseDragged(with e: NSEvent) {
            guard let old = last else { return }
            last = e.locationInWindow.x
            onMove(e.locationInWindow.x - old)
        }
        override func mouseUp(with e: NSEvent) {
            last = nil
            onEnd()
        }
    }
}

private struct ChatPanel: View {
    @Environment(Browser.self) private var browser
    @State private var showsList = false

    var body: some View {
        let chats = browser.chats
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                IconButton("clock.arrow.circlepath", "Geçmiş sohbetler", selected: showsList) { showsList.toggle() }
                Text(chats.panel.map { $0.title.isEmpty ? "Yeni sohbet" : $0.title } ?? "").font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                IconButton("square.and.pencil", "Yeni sohbet", enabled: chats.panel?.isEmpty == false) { chats.showInPanel(chats.new().id) }
                IconButton("arrow.up.left.and.arrow.down.right", "Sekmede aç") {
                    if let id = chats.panelID {
                        browser.showChat(id)
                        browser.showsChat = false
                    }
                }
                IconButton("xmark", "Paneli kapat") { browser.showsChat = false }
            }
            .padding(.horizontal, 8).frame(height: 40)
            Divider()
            if showsList {
                ChatList(selected: chats.panelID) {
                    chats.showInPanel($0)
                    showsList = false
                }
            } else if let c = chats.panel {
                ChatView(conversation: c).id(c.id)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { if chats.panelID == nil { chats.showInPanel(chats.new().id) } }
    }
}

/// wox://sohbet/<kimlik>
struct ChatPage: View {
    let tab: Tab
    @Environment(Browser.self) private var browser

    var body: some View {
        let chats = browser.chats, id = InternalPage.chatID(tab.url)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Button { tab.load(InternalPage.chatURL(chats.new().id)) } label: {
                    Label("Yeni Sohbet", systemImage: "square.and.pencil").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 8)
                ChatList(selected: id) { tab.load(InternalPage.chatURL($0)) }
            }
            .frame(width: 230)
            Divider()
            if let id {
                let c = chats.conversation(id)
                ChatView(conversation: c, isWide: true).id(id)
                    .onChange(of: c.title, initial: true) { _, t in tab.rename(t.isEmpty ? InternalPage.chat.title : t) }
            } else {
                Color.clear.onAppear { tab.load(InternalPage.chatURL(chats.new().id)) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Geçmiş sohbetler.
private struct ChatList: View {
    let selected: Conversation.ID?
    let open: (Conversation.ID) -> Void
    @Environment(Browser.self) private var browser
    @State private var query = ""
    @State private var deleting: ChatSummary?

    var body: some View {
        let q = PaletteSearch.fold(query.trimmingCharacters(in: .whitespaces))
        let list = browser.chats.list.filter { q.isEmpty || PaletteSearch.fold($0.title).contains(q) }
        VStack(spacing: 8) {
            PageSearchField(prompt: "Sohbetlerde ara", text: $query).controlSize(.small).padding(.horizontal, 10).padding(.top, 8)
            ScrollView {
                LazyVStack(spacing: 2) { ForEach(list) { row($0) } }.padding(.horizontal, 8).padding(.bottom, 8)
            }
            .overlay {
                if list.isEmpty {
                    Text(q.isEmpty ? (browser.isTemporary ? "Geçici pencerede sohbetler saklanmaz." : "Henüz sohbet yok.") : "Eşleşen sohbet yok.")
                        .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
        }
        .task { await browser.chats.loadList() }
        .confirmationDialog("“\(deleting?.title ?? "")” silinsin mi?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { c in
            Button("Sil", role: .destructive) { browser.chats.delete(c.id) }
            Button("Vazgeç", role: .cancel) {}
        } message: { _ in Text("Sohbet bu Mac'ten kalıcı olarak silinir.") }
    }

    private func row(_ c: ChatSummary) -> some View {
        HStack(spacing: 4) {
            Button { open(c.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title).font(.system(size: 13)).lineLimit(1)
                    Text(c.updated.formatted(.relative(presentation: .named).locale(Locale(identifier: "tr_TR")))).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            IconButton("trash", "Sohbeti sil") { deleting = c }.foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 6)
        .background(.quaternary.opacity(c.id == selected ? 0.8 : 0), in: .rect(cornerRadius: 8))
        .contextMenu {
            Button("Yeni Sekmede Aç") { browser.showChat(c.id) }
            Button("Sil…", role: .destructive) { deleting = c }
        }
    }
}

/// Mesajlar ve yazı kutusu.
private struct ChatView: View {
    @Bindable var conversation: Conversation
    var isWide = false
    @Environment(Browser.self) private var browser
    @Environment(ProfileManager.self) private var manager
    @FocusState private var isWriting: Bool

    var body: some View {
        let account = browser.chats.account, profile = browser.chats.profile
        VStack(spacing: 0) {
            if conversation.isEmpty, account.isLoaded(for: profile), account.key(for: profile) == nil {
                noKey
            } else {
                if conversation.isEmpty { greeting } else { messages }
                composer(account.models(for: profile))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: account.key(for: profile)) {
            await account.loadModels(for: profile)
            isWriting = true
        }
        // Yanıttaki bağlantılar bu pencerede yeni sekmede açılır.
        .environment(\.openURL, OpenURLAction { url in
            browser.newTab(url: url)
            return .handled
        })
    }

    private var noKey: some View {
        VStack(spacing: 14) {
            Image(systemName: "key").font(.system(size: 34)).foregroundStyle(.tint)
            Text("Claude ile sohbet et").font(.system(size: 18, weight: .semibold))
            Text("Bir kez API anahtarını gir, bütün profillerde kullan.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Anahtarı Gir…") { manager.showSettings(.claude) }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var greeting: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles").font(.system(size: 30)).foregroundStyle(.tint)
            Text("Ne sormak istersin?").font(.system(size: 18, weight: .semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var messages: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(conversation.messages) { m in
                    MessageRow(message: m, regenerate: m.id == conversation.messages.last?.id && !conversation.isResponding ? { conversation.regenerate() } : nil)
                }
                StreamingRow(conversation: conversation)
                if let error = conversation.error {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).textSelection(.enabled)
                        HStack {
                            if conversation.canRetry { Button("Yeniden Dene") { conversation.retry() } }
                            if error.kind == .key { Button("Anahtarı Değiştir…") { manager.showSettings(.claude) } }
                        }
                    }
                }
            }
            .font(.system(size: 14))
            .padding(.horizontal, isWide ? 24 : 16).padding(.vertical, 18)
            .frame(maxWidth: isWide ? 800 : .infinity).frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
    }

    private func composer(_ models: [ClaudeModel]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Claude'a yaz", text: $conversation.draft, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(1...10)
                .focused($isWriting)
                .onKeyPress(keys: [.return], phases: .down) { key in
                    // ⇧ ya da ⌥ ile Return yeni satır açar.
                    if key.modifiers.contains(.shift) || key.modifiers.contains(.option) {
                        let window = NSApp.currentEvent?.window ?? NSApp.keyWindow
                        (window?.firstResponder as? NSTextView)?.insertNewlineIgnoringFieldEditor(nil)
                    } else {
                        conversation.send()
                    }
                    return .handled
                }
            HStack(spacing: 8) {
                Picker("Model", selection: $conversation.model) {
                    if !models.contains(where: { $0.id == conversation.model }) {
                        Text(ClaudeModel.known.first { $0.id == conversation.model }?.name ?? conversation.model).tag(conversation.model)
                    }
                    ForEach(models) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).controlSize(.small).fixedSize().help("Model")
                Spacer()
                if conversation.isResponding {
                    round("stop.fill", "Yanıtı durdur") { conversation.stop() }
                } else {
                    round("arrow.up", "Gönder") { conversation.send() }
                        .disabled(conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
        .padding(.horizontal, isWide ? 24 : 10).padding(.bottom, isWide ? 20 : 10).padding(.top, 6)
        .frame(maxWidth: isWide ? 800 : .infinity)
    }

    private func round(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 12, weight: .bold)).frame(width: 14, height: 18) }
            .buttonStyle(.borderedProminent).buttonBorderShape(.circle).help(label).accessibilityLabel(label)
    }
}

/// Yalnızca bu satır yazılan metni izler; eski mesajlar yeniden çizilmez.
private struct StreamingRow: View {
    let conversation: Conversation

    var body: some View {
        if let text = conversation.streaming {
            if text.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Düşünüyor…").foregroundStyle(.secondary)
                }
            } else {
                MarkdownView(text: text).equatable()
            }
        }
    }
}

private struct MessageRow: View {
    let message: ChatMessage
    let regenerate: (() -> Void)?

    var body: some View {
        if message.role == .user {
            Text(message.text).textSelection(.enabled).lineSpacing(3)
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(.tint.opacity(0.18), in: .rect(cornerRadius: 16))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 36)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                MarkdownView(text: message.text).equatable()
                HStack(spacing: 0) {
                    CopyButton(text: message.text)
                    if let regenerate { IconButton("arrow.clockwise", "Yeniden yanıtla", action: regenerate).scaleEffect(0.85) }
                    if let note = message.note { Text(note).font(.system(size: 12)).padding(.leading, 6) }
                }
                .foregroundStyle(.secondary).padding(.leading, -7)
            }
        }
    }
}
