import SwiftUI

struct SetupView: View {
    enum Mode { case initial, replace }
    let mode: Mode
    @ObservedObject var services: AppServices
    var onDone: () -> Void
    @State private var keyInput = ""
    @State private var errorText: String?
    @State private var preview: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ShotIdentity(title: AppConstants.productName,
                         subtitle: mode == .initial ? "Add your Nostr account" : "Change your Nostr account")
            if let preview {
                Text("Public identity for future posts")
                Text(preview).font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if mode == .replace {
                    Text("Keep a backup of your current key. Replacing it removes it from this app. Existing drafts will publish under the new account. Unconfirmed posts stay tied to the previous account.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Your private key stays in this Mac’s Keychain.")
                SecureField("nsec1… or 64 hex characters", text: $keyInput)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .disabled(busy)
            }
            if let errorText { Text(errorText).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") {
                    keyInput = ""
                    onDone()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(busy)
                if preview == nil {
                    Button("Review Account") { check() }
                        .shotPrimary()
                        .keyboardShortcut(.defaultAction)
                        .disabled(keyInput.isEmpty || busy)
                } else {
                    Button(mode == .initial ? "Use Account" : "Replace Key") { commit() }
                        .shotPrimary()
                        .disabled(busy || services.changingIdentityBlocked || services.replacingKey)
                }
            }
        }
        .padding(22)
        .frame(width: 450)
        .background(ShotBackdrop())
        .tint(ShotStyle.violet)
        .interactiveDismissDisabled(busy)
    }

    private func check() {
        busy = true
        errorText = nil
        Task {
            defer { busy = false }
            do { preview = try await services.keyManager.preview(keyInput) }
            catch { errorText = (error as? KeyManager.ImportError)?.userMessage ?? "Couldn’t read this key." }
        }
    }

    private func commit() {
        guard !busy, !services.changingIdentityBlocked, !services.replacingKey else { return }
        busy = true
        services.replacingKey = true
        Task {
            defer { busy = false; services.replacingKey = false }
            do {
                try await services.keyManager.importKey(keyInput)
                keyInput = ""
                await services.reloadAccount()
                services.resetReceipt()
                onDone()
            } catch {
                errorText = (error as? KeyManager.ImportError)?.userMessage ?? "Couldn’t store this key."
            }
        }
    }
}

extension KeyManager.ImportError {
    var userMessage: String {
        switch self {
        case .invalidKey(let message): message
        case .keychainFailure: "Couldn’t store the key in your Keychain."
        }
    }
}
