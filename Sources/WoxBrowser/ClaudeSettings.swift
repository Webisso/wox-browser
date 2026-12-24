import SwiftUI

struct ClaudeSettings: View {
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        let account = manager.claude
        Form {
            Section {
                KeyEditor(account: account, profile: nil)
            } header: { Text("API anahtarı") } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Bütün profillerde kullanılır. macOS Anahtar Zinciri'nde saklanır ve yalnızca Anthropic'e gönderilir. Kullanım, anahtarın hesabından ücretlendirilir.")
                    Button("Claude Console'dan anahtar al") { manager.current?.newTab(url: URL(string: "https://platform.claude.com/settings/keys")!) }
                        .buttonStyle(.link)
                }
            }
            Section {
                ForEach(manager.profiles) { ProfileKeyRow(account: account, profile: $0) }
            } header: { Text("Profile özel anahtar") } footer: { Text("İsteğe bağlı. Anahtarı olmayan profil ortak anahtarı kullanır.") }
        }
        .task {
            await account.load(for: nil)
            for p in manager.profiles { await account.load(for: p.id) }
        }
    }
}

private struct ProfileKeyRow: View {
    let account: ClaudeAccount
    let profile: Profile
    @State private var isEditing = false

    var body: some View {
        if isEditing || account.ownKey(for: profile.id) != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(profile.name).fontWeight(.medium)
                    Spacer()
                    if account.ownKey(for: profile.id) == nil { Button("Vazgeç") { isEditing = false } }
                }
                KeyEditor(account: account, profile: profile.id) { isEditing = false }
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

/// Anahtarı yazma, deneme ve kaydetme.
private struct KeyEditor: View {
    enum Status: Equatable { case none, testing, good(Int), bad(String) }

    let account: ClaudeAccount
    let profile: Profile.ID?
    var onSaved: () -> Void = {}
    @State private var text = ""
    @State private var status = Status.none
    /// Doğruluğu denenmiş yazı; yalnızca bu kaydedilebilir.
    @State private var tested: String?
    @State private var isReplacing = false

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let saved = account.ownKey(for: profile), !isReplacing {
                HStack {
                    Label { Text(ClaudeAccount.masked(saved)).monospaced() } icon: { Image(systemName: "key.fill").foregroundStyle(.tint) }
                    Spacer()
                    Button("Dene") { test(saved) }.disabled(status == .testing)
                    Button("Değiştir…") { isReplacing = true; status = .none }
                    Button("Kaldır", role: .destructive) {
                        Task { await account.remove(for: profile) }
                        status = .none
                    }
                }
            } else {
                HStack {
                    SecureField("Anahtar", text: $text, prompt: Text("sk-ant-…")).labelsHidden().textFieldStyle(.roundedBorder)
                        .onSubmit { test(typed) }
                    Button("Dene") { test(typed) }.disabled(typed.isEmpty || status == .testing)
                    Button("Kaydet", action: save).buttonStyle(.borderedProminent).disabled(tested != typed || typed.isEmpty)
                    if isReplacing { Button("Vazgeç", action: reset) }
                }
            }
            switch status {
            case .none: EmptyView()
            case .testing: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Deneniyor…").foregroundStyle(.secondary) }
            case .good(let n): Label("Anahtar çalışıyor, \(n) model kullanılabiliyor.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .bad(let why): Label(why, systemImage: "xmark.circle.fill").foregroundStyle(.red)
            }
        }
        .onChange(of: text) { if tested != typed { tested = nil; status = .none } }
    }

    private func reset() { text = ""; tested = nil; status = .none; isReplacing = false }

    private func test(_ key: String) {
        guard !key.isEmpty, status != .testing else { return }
        status = .testing
        Task {
            do {
                let n = try await account.test(key)
                tested = key
                status = .good(n)
            } catch { status = .bad(error.localizedDescription) }
        }
    }

    private func save() {
        let key = typed
        Task {
            do {
                try await account.save(key, for: profile)
                reset()
                onSaved()
            } catch { status = .bad(error.localizedDescription) }
        }
    }
}
