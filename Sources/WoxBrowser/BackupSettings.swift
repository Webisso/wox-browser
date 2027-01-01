import SwiftUI
import UniformTypeIdentifiers

struct BackupSettings: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case export = "Dışa Aktar", restore = "İçe Aktar"
        var id: Self { self }
    }

    @Environment(ProfileManager.self) private var manager
    @State private var mode = Mode.export

    var body: some View {
        VStack(spacing: 0) {
            Picker("İşlem", selection: $mode) { ForEach(Mode.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 12)
                .disabled(manager.isBackupBusy)
            switch mode {
            case .export: BackupExport()
            case .restore: BackupImport()
            }
        }
    }

    static var fileType: UTType { UTType(filenameExtension: BackupFile.ending) ?? .data }

    static func show(_ title: String, _ lines: [String], isProblem: Bool = false) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = lines.joined(separator: "\n")
        a.alertStyle = isProblem ? .warning : .informational
        a.runModal()
    }
}

// MARK: Dışa aktarma

private struct BackupExport: View {
    @Environment(ProfileManager.self) private var manager
    @State private var entries: [BackupIndex.Entry]?
    @State private var selection: Set<BackupItem> = []
    @State private var asksPassword = false

    var body: some View {
        VStack(spacing: 0) {
            if let entries {
                Form {
                    Section {} footer: {
                        Text("Seçtiklerin, belirlediğin parolayla şifrelenmiş tek bir dosyaya yazılır. Dosyayı başka bir Mac'te de açabilirsin.")
                    }
                    BackupChecklist(profiles: manager.profiles, entries: entries, selection: $selection) { _ in EmptyView() }
                    Section {} footer: {
                        Text("Yedeğe girmeyenler: SSH özel anahtar dosyaları (yalnızca yolları yazılır), indirilen dosyaların kendileri ve sitelerin IndexedDB verileri. Bu yüzden bazı sitelerde yeniden giriş yapman gerekebilir.")
                    }
                }
                BackupBar(entries: entries, selection: $selection, action: "Dışa Aktar…", busy: "Yedekleniyor…") { asksPassword = true }
            } else {
                ProgressView("Veriler okunuyor…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            let found = await manager.backupEntries()
            guard !Task.isCancelled else { return }
            selection = Set(found.map(\.item))
            entries = found
        }
        .sheet(isPresented: $asksPassword) {
            PasswordSheet(isNew: true) { password in
                asksPassword = false
                // Kaydetme penceresi, bu pencere kapandıktan sonra açılsın.
                Task { await save(password) }
                return nil
            }
        }
    }

    private func save(_ password: String) async {
        try? await Task.sleep(for: .milliseconds(350))
        let panel = NSSavePanel()
        panel.title = "Yedeği Kaydet"
        panel.prompt = "Kaydet"
        panel.allowedContentTypes = [BackupSettings.fileType]
        panel.directoryURL = .documentsDirectory
        panel.nameFieldStringValue = "WoxBrowser Yedeği \(Date.now.formatted(.iso8601.year().month().day())).\(BackupFile.ending)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let warnings = try await manager.exportBackup((entries ?? []).filter { selection.contains($0.item) }, to: url, password: password)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            BackupSettings.show("Yedek hazır", ["\(url.lastPathComponent) (\(size.formatted(.byteCount(style: .file))))", "Parolanı unutma; onsuz bu dosya açılamaz."] + warnings)
        } catch PasswordProblem.cancelled {
        } catch { BackupSettings.show("Yedek alınamadı", [error.localizedDescription], isProblem: true) }
    }
}

// MARK: İçe aktarma

private struct BackupImport: View {
    @Environment(ProfileManager.self) private var manager
    @State private var file: URL?
    @State private var password = ""
    @State private var index: BackupIndex?
    @State private var selection: Set<BackupItem> = []
    @State private var targets: [Profile.ID: BackupTarget] = [:]
    @State private var asksPassword = false
    @State private var asksToStart = false

    private var chosen: [Profile] { index?.profiles.filter { p in selection.contains { $0.profile == p.id } } ?? [] }
    private var overwritten: [Profile] {
        chosen.compactMap { if case .existing(let id)? = targets[$0.id] { manager.profile(id) } else { nil } }
    }
    /// İki profil aynı yere yüklenemez.
    private var hasClash: Bool { Set(overwritten.map(\.id)).count < overwritten.count }

    var body: some View {
        VStack(spacing: 0) {
            if let index, let file {
                Form {
                    Section {
                        LabeledContent(file.lastPathComponent) { Button("Başka Dosya…", action: choose).disabled(manager.isBackupBusy) }
                    } footer: {
                        Text("\(index.date.formatted(date: .long, time: .shortened)) tarihinde WoxBrowser \(index.app) ile alındı.")
                    }
                    BackupChecklist(profiles: index.profiles, entries: index.entries, selection: $selection) { p in
                        Picker("Nereye yüklensin", selection: Binding { targets[p.id] ?? .new } set: { targets[p.id] = $0 }) {
                            Text("Yeni profil olarak").tag(BackupTarget.new)
                            ForEach(manager.profiles) { Text("“\($0.name)” profilinin yerine").tag(BackupTarget.existing($0.id)) }
                        }
                    }
                }
                if hasClash {
                    Label("İki profil aynı profilin yerine yüklenemez.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).padding(.bottom, 8)
                }
                BackupBar(entries: index.entries, selection: $selection, action: "İçe Aktar…", busy: "Geri yükleniyor…", isReady: !hasClash) { asksToStart = true }
            } else {
                ContentUnavailableView {
                    Label("Yedekten geri yükle", systemImage: "arrow.counterclockwise")
                } description: {
                    Text("Dosyayı seçip parolasını yazınca içindekileri görürsün. Neyin nereye yükleneceğini sen belirlersin.")
                } actions: {
                    Button("Yedek Dosyası Seç…", action: choose).buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $asksPassword) {
            PasswordSheet(isNew: false) { typed in
                guard let file else { return nil }
                do {
                    let found = try await manager.readBackup(file, password: typed)
                    password = typed
                    selection = Set(found.entries.map(\.item))
                    targets = Dictionary(uniqueKeysWithValues: found.profiles.map { ($0.id, manager.defaultTarget(of: $0)) })
                    index = found
                    asksPassword = false
                    return nil
                } catch { return error.localizedDescription }
            }
        }
        .confirmationDialog("Seçilenler geri yüklensin mi?", isPresented: $asksToStart) {
            Button("İçe Aktar", role: overwritten.isEmpty ? nil : .destructive) { Task { await start() } }
            Button("Vazgeç", role: .cancel) {}
        } message: { Text(explanation) }
    }

    private var explanation: String {
        var lines: [String] = []
        if !overwritten.isEmpty {
            lines.append("\(overwritten.map { "“\($0.name)”" }.formatted(.list(type: .and).locale(Locale(identifier: "tr")))) profilinde seçtiğin bölümler yedektekilerle değişir; eskileri Çöp Sepeti'ne taşınır. Çerezler mevcutların üstüne eklenir. Açık pencereleri kapanıp yeniden açılır.")
        }
        if selection.contains(where: { $0.profile == nil }) { lines.append("Ortak ayarların ve anahtarların yedektekilerle değişir.") }
        return lines.isEmpty ? "Yeni profil olarak eklenir; mevcut profillerin değişmez." : lines.joined(separator: "\n")
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Yedek Dosyası Seç"
        panel.prompt = "Seç"
        panel.allowedContentTypes = [BackupSettings.fileType]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        (file, index, password) = (url, nil, "")
        asksPassword = true
    }

    private func start() async {
        guard let file, let index else { return }
        if !overwritten.isEmpty {
            guard ProfileManager.confirmDisconnecting(manager.liveTerminals), ProfileManager.confirmDiscarding(manager.unsavedDatabases), ProfileManager.confirmStopping(manager.runningDownloads) else { return }
        }
        do {
            let warnings = try await manager.importBackup(file, password: password, index: index, items: selection, targets: targets)
            BackupSettings.show(warnings.isEmpty ? "Geri yüklendi" : "Bazı bölümler yüklenemedi",
                                warnings.isEmpty ? ["Seçtiklerinin hepsi yüklendi."] : warnings, isProblem: !warnings.isEmpty)
            (self.file, self.index, password) = (nil, nil, "")
        } catch { BackupSettings.show("Geri yüklenemedi", [error.localizedDescription], isProblem: true) }
    }
}

// MARK: Ortak parçalar

/// Ortak bölümler ve profil profil açılan kutucuklar.
private struct BackupChecklist<Extra: View>: View {
    let profiles: [Profile]
    let entries: [BackupIndex.Entry]
    @Binding var selection: Set<BackupItem>
    @ViewBuilder let extra: (Profile) -> Extra
    @State private var closed: Set<Profile.ID> = []

    private func isOn(_ item: BackupItem) -> Binding<Bool> {
        Binding { selection.contains(item) } set: { if $0 { selection.insert(item) } else { selection.remove(item) } }
    }

    private func row(_ e: BackupIndex.Entry) -> some View {
        Toggle(isOn: isOn(e.item)) {
            HStack {
                Label(e.item.kind.name, systemImage: e.item.kind.symbol)
                Spacer()
                Text(e.detail).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .toggleStyle(.checkbox)
    }

    var body: some View {
        let shared = entries.filter { $0.item.profile == nil }
        if !shared.isEmpty {
            Section("Bütün profillerde ortak") { ForEach(shared) { row($0) } }
        }
        ForEach(profiles) { p in
            let own = entries.filter { $0.item.profile == p.id }
            Section {
                DisclosureGroup(isExpanded: Binding { !closed.contains(p.id) } set: { if $0 { closed.remove(p.id) } else { closed.insert(p.id) } }) {
                    ForEach(own) { row($0).padding(.leading, 22).padding(.vertical, 2) }
                } label: {
                    HStack {
                        // Bir kısmı seçiliyse kutuda çizgi görünür.
                        Toggle(sources: own.map { isOn($0.item) }, isOn: \.self) { Text(p.name).fontWeight(.medium) }
                            .toggleStyle(.checkbox)
                        Spacer()
                        Text("\(own.count { selection.contains($0.item) }) / \(own.count)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                if own.contains(where: { selection.contains($0.item) }) { extra(p) }
            }
        }
    }
}

private struct BackupBar: View {
    @Environment(ProfileManager.self) private var manager
    let entries: [BackupIndex.Entry]
    @Binding var selection: Set<BackupItem>
    let action: String
    let busy: String
    var isReady = true
    let run: () -> Void

    var body: some View {
        Divider()
        HStack {
            Button("Tümünü Seç") { selection = Set(entries.map(\.item)) }.disabled(selection.count == entries.count)
            Button("Seçimi Kaldır") { selection = [] }.disabled(selection.isEmpty)
            Spacer()
            if manager.isBackupBusy {
                ProgressView().controlSize(.small)
                Text(busy).foregroundStyle(.secondary)
            }
            Button(action, action: run).buttonStyle(.borderedProminent).disabled(selection.isEmpty || !isReady || manager.isBackupBusy)
        }
        .padding(12)
    }
}

private struct PasswordSheet: View {
    /// Yeni parola iki kez yazılır.
    let isNew: Bool
    /// Hata metni döner; nil ise tamam.
    let done: (String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var again = ""
    @State private var problem: String?
    @State private var isWorking = false

    private var isReady: Bool { isNew ? password.count >= BackupFile.minimumPassword && password == again : !password.isEmpty }
    private var hint: String? {
        if let problem { return problem }
        guard isNew else { return nil }
        if !password.isEmpty, password.count < BackupFile.minimumPassword { return "En az \(BackupFile.minimumPassword) karakter olmalı." }
        return !again.isEmpty && again != password ? "Parolalar aynı değil." : nil
    }

    private func submit() {
        guard isReady, !isWorking else { return }
        isWorking = true
        Task {
            problem = await done(password)
            isWorking = false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "Yedek için parola belirle" : "Yedeğin parolasını yaz").font(.headline)
            if isNew {
                Text("Yedeği yalnızca bu parola açar. Unutursan geri getirmenin yolu yok.").foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SecureField("Parola", text: $password).onSubmit(submit)
            if isNew { SecureField("Parola (yeniden)", text: $again).onSubmit(submit) }
            Text(hint ?? " ").font(.callout).foregroundStyle(.red)
            HStack {
                if isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Devam" : "Aç", action: submit).keyboardShortcut(.defaultAction).disabled(!isReady || isWorking)
            }
        }
        .textFieldStyle(.roundedBorder)
        .onChange(of: password) { problem = nil }
        .padding(20)
        .frame(width: 380)
    }
}
