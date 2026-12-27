import SwiftUI

struct WiroSettings: View {
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        let account = manager.wiro
        Form {
            Section {
                WiroKeyEditor(account: account, profile: nil)
            } header: { Text("Wiro API anahtarı") } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nano Banana 2 ve Seedream 5.5 ile görsel üretmek için bütün profillerde kullanılır. macOS Anahtar Zinciri'nde saklanır ve yalnızca Wiro'ya gönderilir. Her görsel, anahtarın Wiro hesabından ücretlendirilir.")
                    Button("Wiro'da proje oluştur ve anahtar al") { manager.current?.newTab(url: URL(string: "https://wiro.ai/panel/project/new")!) }
                        .buttonStyle(.link)
                }
            }
            Section {
                ForEach(manager.profiles) { WiroProfileRow(account: account, profile: $0) }
            } header: { Text("Profile özel anahtar") } footer: { Text("İsteğe bağlı. Anahtarı olmayan profil ortak anahtarı kullanır.") }
        }
        .task {
            await account.load(for: nil)
            for p in manager.profiles { await account.load(for: p.id) }
        }
    }
}

private struct WiroProfileRow: View {
    let account: WiroAccount
    let profile: Profile
    @State private var isEditing = false

    var body: some View {
        if isEditing || account.ownKeys(for: profile.id) != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(profile.name).fontWeight(.medium)
                    Spacer()
                    if account.ownKeys(for: profile.id) == nil { Button("Vazgeç") { isEditing = false } }
                }
                WiroKeyEditor(account: account, profile: profile.id) { isEditing = false }
            }
        } else {
            LabeledContent(profile.name) {
                HStack {
                    Text("Ortak anahtar").foregroundStyle(.secondary)
                    Button("Ayrı Anahtar Gir…") { isEditing = true }
                }
            }
        }
    }
}

/// API key ve secret'ı yazma, deneme ve kaydetme.
private struct WiroKeyEditor: View {
    enum Status: Equatable { case none, testing, good, bad(String) }

    let account: WiroAccount
    let profile: Profile.ID?
    var onSaved: () -> Void = {}
    @State private var key = ""
    @State private var secret = ""
    @State private var status = Status.none
    /// Doğruluğu denenmiş değerler; yalnızca bunlar kaydedilebilir.
    @State private var tested: WiroKeys?
    @State private var isReplacing = false

    private var typed: WiroKeys {
        WiroKeys(key: key.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let saved = account.ownKeys(for: profile), !isReplacing {
                HStack {
                    Label { Text(WiroAccount.masked(saved)).monospaced() } icon: { Image(systemName: "key.fill").foregroundStyle(.tint) }
                    Text(saved.secret.isEmpty ? "Secret yok" : "Secret kayıtlı").foregroundStyle(.secondary)
                    Spacer()
                    Button("Dene") { test(saved) }.disabled(status == .testing)
                    Button("Değiştir…") { isReplacing = true; status = .none }
                    Button("Kaldır", role: .destructive) {
                        Task { await account.remove(for: profile) }
                        status = .none
                    }
                }
            } else {
                Grid(alignment: .leading, verticalSpacing: 8) {
                    GridRow {
                        Text("API key")
                        SecureField("API key", text: $key, prompt: Text("Projenin API key değeri")).onSubmit { test(typed) }
                    }
                    GridRow {
                        Text("Secret key")
                        SecureField("Secret key", text: $secret, prompt: Text("Projenin API secret değeri")).onSubmit { test(typed) }
                    }
                }
                .labelsHidden().textFieldStyle(.roundedBorder)
                HStack {
                    Text("Projede “API Key Only” seçiliyse secret boş kalabilir.").font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    if isReplacing { Button("Vazgeç", action: reset) }
                    Button("Dene") { test(typed) }.disabled(typed.key.isEmpty || status == .testing)
                    Button("Kaydet", action: save).buttonStyle(.borderedProminent).disabled(tested != typed || typed.key.isEmpty)
                }
            }
            switch status {
            case .none: EmptyView()
            case .testing: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Deneniyor…").foregroundStyle(.secondary) }
            case .good: Label("Anahtar çalışıyor.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .bad(let why): Label(why, systemImage: "xmark.circle.fill").foregroundStyle(.red)
            }
        }
        .onChange(of: typed) { if tested != typed { tested = nil; status = .none } }
    }

    private func reset() { key = ""; secret = ""; tested = nil; status = .none; isReplacing = false }

    private func test(_ k: WiroKeys) {
        guard !k.key.isEmpty, status != .testing else { return }
        status = .testing
        Task {
            do {
                try await account.test(k)
                tested = k
                status = .good
            } catch { status = .bad(WiroError.from(error).localizedDescription) }
        }
    }

    private func save() {
        let k = typed
        Task {
            do {
                try await account.save(k, for: profile)
                reset()
                onSaved()
            } catch { status = .bad(error.localizedDescription) }
        }
    }
}
