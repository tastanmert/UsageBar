import SwiftUI

/// The ElevenLabs key field, in the Add account sheet and in the sheet that changes the key. The
/// field hides what is typed; the key is tried before it is kept (ElevenLabsKeyEntry).
struct ElevenLabsKeyView: View {
    /// Already added: this replaces the key in use.
    let replacing: Bool
    let dismiss: () -> Void
    @State private var entry = ElevenLabsKeyEntry(
        check: { await ElevenLabsFetch.read(key: $0) },
        store: { ElevenLabsKeychain().save($0) },
        explain: ElevenLabsProvider.explain)
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                SecureField(L("ElevenLabs API key"), text: $entry.text)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .disabled(entry.phase == .checking)
                    .onSubmit(submit)
                Link(L("Open the API keys page at ElevenLabs"), destination: ElevenLabsFetch.keysPage)
                    .font(.caption)
            }
            Text(L("Read access to User (user_read) is all the key needs. UsageBar keeps it in your login keychain and sends it only to ElevenLabs."))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            #if DEBUG
            if ElevenLabsFetch.isStandIn {
                Text(verbatim: "Test server \(ElevenLabsFetch.base.absoluteString): only sk_test_ keys are sent")
                    .font(.caption).foregroundStyle(.orange)
            }
            #endif
            if case .failed(let title, let detail) = entry.phase {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.subheadline)
                        if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) {
                if entry.phase == .checking {
                    ProgressView().controlSize(.small)
                    Text(L("Checking…")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(replacing ? L("Save") : L("Add account"), action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!entry.canSubmit || DemoUsage.isActive)
            }
        }
        .onAppear { focused = true }
        // Closed any way at all: the typed key is dropped and a check still out is not kept.
        .onDisappear { entry.close() }
    }

    private func submit() {
        guard !DemoUsage.isActive else { return }
        Task {
            guard await entry.submit() != nil else { return }
            Self.accepted()
            dismiss()
        }
    }

    private static func accepted() {
        let settings = SettingsStore.shared
        // The numbers of the key before this one, a read of it still out included.
        UsageStore.shared.forgetAccount(ElevenLabsProvider.accountID)
        if !settings.isEnabled(ElevenLabsProvider.providerID) {
            settings.setEnabled(ElevenLabsProvider.providerID, true)
            settings.setAccountEnabled(ElevenLabsProvider.accountID, true)
        }
        Task { await UsageStore.shared.refresh(userInitiated: true, scope: RefreshScope(accounts: [ElevenLabsProvider.accountID])) }
    }
}

/// Settings > Accounts, "Change API key…" on the ElevenLabs row.
struct ElevenLabsChangeKeyView: View {
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Change API key")).font(.headline)
            ElevenLabsKeyView(replacing: true, dismiss: dismiss)
        }
        .padding(20)
        .frame(width: 380)
    }
}
