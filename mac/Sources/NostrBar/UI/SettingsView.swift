import KeyboardShortcuts
import ServiceManagement
import SwiftUI

enum SettingsTab: Int, CaseIterable {
    case you, relays, general

    var title: String {
        switch self {
        case .you: "You"
        case .relays: "Relays"
        case .general: "General"
        }
    }

    var symbol: String {
        switch self {
        case .you: "person.crop.circle"
        case .relays: "dot.radiowaves.up.forward"
        case .general: "gearshape"
        }
    }
}

private extension View {
    /// As tall as its content.
    func settingsPage() -> some View {
        formStyle(.grouped).fixedSize(horizontal: false, vertical: true).frame(width: 540).tint(ShotStyle.violet)
    }

    func note() -> some View {
        font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - You

struct YouSettings: View {
    @ObservedObject var services: AppServices
    @State private var sheet: Sheet?
    @State private var problem: String?
    @State private var working = false
    @State private var copied = false
    @State private var sealing = false
    /// The key is being sealed because it is to ask before every post.
    @State private var sealingToAsk = false
    @State private var removing = false

    private enum Sheet: Identifiable {
        case setup(SetupView.Mode)
        case backup(npub: String, nsec: String)
        var id: Int { if case .setup = self { 0 } else { 1 } }
    }

    var body: some View {
        Form {
            switch services.account {
            case .ready(let npub, _):
                identity(npub)
                key
            case .loading:
                Section { HStack { ProgressView().controlSize(.small); Text("Opening your key…") } }
            case .missing:
                Section {
                    Text("You have no Nostr identity on this Mac yet.")
                    Button("Set Up…") { sheet = .setup(.initial) }
                }
            case .denied, .locked, .unreadable:
                Section {
                    Text(services.account.label)
                    Text("Your key is still where it was. Nothing was changed.").note()
                    HStack {
                        Button("Try Again") { Task { await services.reloadAccount() } }
                        Button("Use Another Key…") { sheet = .setup(.replace) }
                    }
                }
            }
            if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle") } }
        }
        .settingsPage()
        .disabled(working)
        .task { await services.refreshProtection() }
        .sheet(item: $sheet) { item in
            switch item {
            case .setup(let mode): SetupView(mode: mode, services: services) { sheet = nil }
            case .backup(let npub, let nsec): BackupView(npub: npub, nsec: nsec) { sheet = nil }
            }
        }
        .confirmationDialog("Seal your key to this Mac?", isPresented: $sealing) {
            Button("I Have a Backup. Seal It") { [sealingToAsk] in
                run { try await services.keyManager.sealStoredKey(asksPerson: sealingToAsk) }
            }
            Button("Back Up First…", action: backUp)
        } message: {
            Text((sealingToAsk ? "Only a sealed key can ask before every post. " : "")
                 + "After this, only this Mac can open the key. A new Mac can’t get it from Time Machine or Migration Assistant, so you need your own backup.")
        }
        .confirmationDialog("Remove your key from this Mac?", isPresented: $removing) {
            Button("Remove", role: .destructive) {
                run {
                    try await services.keyManager.confirmChange("remove your key from this Mac")
                    try await services.keyManager.removeKey()
                    services.resetReceipt()
                }
            }
            Button("Back Up First…", action: backUp)
        } message: {
            Text("Without a backup you can never post as this identity again. Notes you already posted stay on the relays.")
        }
    }

    private func identity(_ npub: String) -> some View {
        Section {
            HStack(spacing: 14) {
                Lights(levels: Array(repeating: 1, count: 5)).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You on Nostr").font(.headline)
                    Text(npub).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(npub)
                }
                Spacer(minLength: 8)
                Button(copied ? "Copied" : "Copy") {
                    Clipboard.copy(npub)
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var sealed: Bool { services.protection?.isSealed == true }
    /// Only the Secure Enclave can make a key wait for you. A key that isn’t sealed yet can still be.
    private var canAsk: Bool { sealed ? services.keyOpens : services.keyManager.canSeal }

    private func seal(toAsk: Bool) {
        sealingToAsk = toAsk
        sealing = true
    }

    @ViewBuilder private var key: some View {
        Section("Private key") {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: !services.keyOpens ? "exclamationmark.triangle.fill" : sealed ? "lock.fill" : "lock.open")
                    .foregroundStyle(sealed && services.keyOpens ? .green : .orange)
                VStack(alignment: .leading, spacing: 3) {
                    switch services.protection {
                    case .enclave, .enclaveAndPerson:
                        Text(services.keyOpens ? "Sealed to this Mac" : "This Mac can’t open your key")
                        Text(services.keyOpens ? "The Secure Enclave guards it. A copied disk or backup can’t open it."
                             : "It was sealed on another Mac, or before this one was erased. Choose Replace… and add it from your backup.").note()
                    default:
                        Text("In your Keychain, not sealed")
                        Text(services.keyManager.canSeal ? "Seal it, and a copied disk or backup can no longer open it."
                             : "This Mac has no Secure Enclave to seal it. Your Mac password protects it.").note()
                    }
                }
                Spacer(minLength: 8)
                if services.protection == .keychain, services.keyManager.canSeal { Button("Seal…") { seal(toAsk: false) } }
            }
            if services.readableCopyRemains {
                HStack {
                    Label("An older, unsealed key is still in your Keychain.", systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Delete Copy") { run { try await services.keyManager.removeReadableCopy() } }
                }
            }
            Toggle(isOn: Binding(get: { services.protection?.asksPerson == true }, set: { asks in
                if sealed { run { try await services.keyManager.setAsksPerson(asks) } } else { seal(toAsk: true) }
            })) {
                Text("Ask before every post")
                Text(sealed || canAsk ? "With Touch ID or your Mac password. Then no other program can post as you."
                     : "This needs a Secure Enclave, which this Mac doesn’t have.").note()
            }
            .disabled(!canAsk || services.changingIdentityBlocked)
        }
        Section {
            HStack {
                Button("Back Up Key…", action: backUp)
                Spacer()
                Button("Replace…") { sheet = .setup(.replace) }
                Button("Remove…", role: .destructive) { removing = true }
            }
            .disabled(services.changingIdentityBlocked)
        }
    }

    private func backUp() {
        run {
            guard let npub = services.account.npub else { return }
            sheet = .backup(npub: npub, nsec: try await services.keyManager.backup())
        }
    }

    /// Runs one change at a time and shows what is true afterwards.
    private func run(_ change: @escaping @MainActor () async throws -> Void) {
        guard !working, !services.changingIdentityBlocked else { return }
        working = true
        problem = nil
        Task {
            do { try await change() }
            catch KeyManager.KeyFailure.declined {}
            catch { problem = (error as? KeyManager.KeyFailure)?.advice ?? "That didn’t work. Your key is unchanged." }
            await services.reloadAccount()
            working = false
        }
    }
}

private extension KeyManager.KeyFailure {
    var advice: String {
        switch self {
        case .leftover(let account):
            "macOS kept a copy of your key. Delete “\(account)” in the Keychain Access app."
        case .otherIdentity(let npub):
            "That key belongs to another identity, \(npub.prefix(12))…\(npub.suffix(6)). It was not deleted. To use it, remove your current key first."
        case .cannotOpen:
            "This Mac can’t open your key. Choose Replace… and add it from your backup."
        case .declined, .unavailable, .verification:
            "That didn’t work. Your key is unchanged."
        }
    }
}

/// Shows the private key once, for a password manager.
struct BackupView: View {
    let npub: String
    let nsec: String
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your private key").font(.title2.weight(.semibold))
            Text("Whoever has this key is you on Nostr. Nobody can reset it. Save it in your password manager.")
                .fixedSize(horizontal: false, vertical: true)
            SecretField(nsec: nsec)
            HStack {
                Text(npub).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .tint(ShotStyle.violet)
        .background(PrivateWindow())
    }
}

/// A key that stays hidden until you ask, and leaves the clipboard by itself.
struct SecretField: View {
    let nsec: String
    var onCopy: () -> Void = {}
    @State private var visible = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if visible { KeyText(key: nsec) }
                else { Text("nsec1" + String(repeating: "•", count: 40)).accessibilityLabel("Hidden private key") }
            }
            .font(.system(.body, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button(copied ? "Copied" : "Copy") {
                    Clipboard.copySecret(nsec)
                    copied = true
                    onCopy()
                }
                Button(visible ? "Hide" : "Show") { visible.toggle() }
                Spacer()
                if copied { Text("Leaves the clipboard in one minute").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(14)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A whole key on two even lines. macOS would break it with a hyphen, which isn’t part of the key.
struct KeyText: View {
    let key: String

    var body: some View {
        Text(Self.lines(key)).fixedSize().accessibilityLabel(key)
    }

    static func lines(_ key: String) -> String {
        let half = key.index(key.startIndex, offsetBy: (key.count + 1) / 2)
        return key[..<half] + "\n" + key[half...]
    }
}

/// Asks macOS to leave this window out of screenshots and shared screens.
struct PrivateWindow: NSViewRepresentable {
    final class Marker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.sharingType = .none
        }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {}
}

// MARK: - Relays

struct RelaySettings: View {
    @ObservedObject var services: AppServices
    @ObservedObject private var lights: RelayLights
    @State private var address = ""
    @State private var problem: String?
    @State private var host: String

    init(services: AppServices) {
        self.services = services
        lights = services.relayLights
        _host = State(initialValue: services.blossomServer?.absoluteString ?? "")
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 18) {
                    Lights(levels: lights.levels(for: services.relays)).frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(headline).font(.headline)
                        Text("Each one keeps its own copy of your posts, so no single company can silence you.").note()
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Your posts go to") {
                ForEach(services.relays, id: \.self) { relay in
                    HStack(spacing: 10) {
                        Circle().fill(lights.isLit(relay) ? AnyShapeStyle(color(of: relay)) : AnyShapeStyle(.quaternary))
                            .frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(name(relay)).lineLimit(1).truncationMode(.middle).help(relay.absoluteString)
                        Spacer()
                        if !lights.isLit(relay) {
                            Text(lights.states[relay] == .connecting ? "Connecting…" : "Not connected")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Button {
                            services.setDestinations(services.relays.filter { $0 != relay })
                            problem = nil
                        } label: { Image(systemName: "minus.circle.fill").symbolRenderingMode(.hierarchical) }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .accessibilityLabel("Remove \(name(relay))")
                    }
                }
                HStack {
                    TextField("New relay", text: $address, prompt: Text("relay.example.com"))
                        .labelsHidden().onSubmit(add)
                    Button("Add", action: add).disabled(address.isEmpty)
                }
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                if services.relays.isEmpty {
                    Button("Use the Standard Relays") {
                        services.setDestinations(AppConstants.defaultRelays.compactMap(RelayURLNormalizer.normalize))
                        problem = nil
                    }
                }
            }
            Section("Images are stored on") {
                HStack {
                    TextField("Image server", text: $host, prompt: Text("https://media.example.com"))
                        .labelsHidden().onSubmit(saveHost)
                    if host != services.blossomServer?.absoluteString {
                        Button("Save", action: saveHost).disabled(BlossomClient.serverURL(host) == nil)
                    } else if services.blossomServer != BlossomClient.defaultServerURL {
                        Button("Reset") { host = BlossomClient.defaultServerURL.absoluteString; saveHost() }
                    }
                }
                .disabled(!services.uploading.isEmpty)
                Text(BlossomClient.serverURL(host) == nil
                     ? "Enter the https address of a Blossom server."
                     : "Images leave this Mac only when you publish. After that they are public.").note()
            }
        }
        .settingsPage()
    }

    private var headline: String {
        let on = services.relays.count { lights.isLit($0) }
        let all = services.relays.count
        if all == 0 { return "No relays" }
        return on == all ? (all == 1 ? "1 relay, connected" : "\(all) relays, all connected") : "\(on) of \(all) relays connected"
    }

    private func name(_ relay: URL) -> String { String(relay.absoluteString.dropFirst("wss://".count)) }

    /// The colour of this relay's light in the mark above.
    private func color(of relay: URL) -> Color {
        let relays = services.relays, most = ShotMark.mostLights
        guard let index = relays.firstIndex(of: relay) else { return ShotStyle.violet }
        let light = relays.count > most ? index * most / relays.count : index
        return Color(cgColor: ShotMark.color(ShotMark.fan(relays.count).lights[min(light, most - 1)].tail))
    }

    private func add() {
        let typed = address.trimmingCharacters(in: .whitespaces)
        guard let relay = RelayURLNormalizer.normalize(typed.contains("://") ? typed : "wss://" + typed) else {
            problem = "That isn’t a relay address. It looks like relay.example.com."
            return
        }
        guard !services.relays.contains(relay) else { problem = "You already use this relay."; return }
        services.setDestinations(services.relays + [relay])
        address = ""
        problem = nil
    }

    private func saveHost() {
        guard let value = BlossomClient.serverURL(host), services.uploading.isEmpty else { return }
        services.configureBlossom(value)
        host = value.absoluteString
    }
}

// MARK: - General

struct GeneralSettings: View {
    @ObservedObject var services: AppServices
    @State private var login = LaunchAtLogin.isEnabled
    @State private var loginProblem: String?
    @State private var sound: Bool

    init(services: AppServices) {
        self.services = services
        _sound = State(initialValue: services.preferences.playSound)
    }

    var body: some View {
        Form {
            Section("Shortcuts, from any app") {
                KeyboardShortcuts.Recorder("Write a post", name: .newPost)
                KeyboardShortcuts.Recorder("Quote the selected text", name: .captureSelection)
                KeyboardShortcuts.Recorder("Speak a post", name: .startDictation)
                Text("Quoting asks for Accessibility access the first time.").note()
            }
            Section {
                Toggle("Open at login", isOn: Binding(get: { login }, set: updateLogin))
                if let loginProblem { Text(loginProblem).note() }
                Toggle("Play a sound when a post is out", isOn: $sound)
                    .onChange(of: sound) { _, value in services.preferences.playSound = value }
            }
            Section {
                LabeledContent("Nostr Shot", value: "Version " + AppConstants.version)
                Link("Source code on GitHub", destination: AppConstants.sourceCode)
            }
        }
        .settingsPage()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = LaunchAtLogin.isEnabled
            if login { loginProblem = nil }
        }
    }

    private func updateLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            loginProblem = SMAppService.mainApp.status == .requiresApproval
                ? "Allow Nostr Shot in System Settings, under Login Items." : nil
        } catch { loginProblem = "macOS didn’t accept the change." }
        login = LaunchAtLogin.isEnabled
    }
}
