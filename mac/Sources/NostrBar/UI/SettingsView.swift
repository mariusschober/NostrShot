import KeyboardShortcuts
import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var services: AppServices
    @State private var showingKey = false
    @State private var address = ""
    @State private var relayError: String?
    @State private var loginError: String?
    @State private var login = LaunchAtLogin.isEnabled
    @State private var states: [URL: RelayState] = [:]
    @State private var sound: Bool

    init(services: AppServices) {
        self.services = services
        _sound = State(initialValue: services.preferences.playSound)
    }

    var body: some View {
        Form {
            Section("Account") {
                HStack {
                    Text(services.account.label)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                    Spacer()
                    switch services.account {
                    case .ready, .missing:
                        Button(services.account == .missing ? "Add Account…" : "Replace Private Key…") { showingKey = true }
                            .disabled(services.signing || !services.sending.isEmpty)
                    case .loading: ProgressView().controlSize(.small)
                    default:
                        Button("Retry Access") { Task { await services.reloadAccount() } }
                    }
                }
            }
            Section("Shortcuts") {
                KeyboardShortcuts.Recorder("New Post", name: .newPost)
                KeyboardShortcuts.Recorder("Capture Selection", name: .captureSelection)
                KeyboardShortcuts.Recorder("Dictate", name: .startDictation)
                Text("Capture Selection requests Accessibility access on first use.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Relays") {
                if services.relays.isEmpty {
                    HStack {
                        Text("Publishing is off.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Restore Defaults") {
                            services.setDestinations(AppConstants.defaultRelays.compactMap(RelayURLNormalizer.normalize))
                            relayError = nil
                        }
                    }
                }
                ForEach(services.relays, id: \.self) { url in
                    HStack(spacing: 8) {
                        let state = states[url] ?? .disconnected
                        Circle().fill(state == .connected ? Color.green : Color.secondary.opacity(0.45))
                            .frame(width: 7, height: 7).accessibilityHidden(true)
                        Text(url.absoluteString).font(.system(.callout, design: .monospaced))
                            .truncationMode(.middle).lineLimit(1).help(url.absoluteString)
                        Spacer()
                        Text(state == .connected ? "Connected" : state == .connecting ? "Connecting" : "Disconnected")
                            .font(.caption).foregroundStyle(.secondary).fixedSize()
                        Button {
                            services.setDestinations(services.relays.filter { $0 != url })
                            relayError = nil
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Remove \(url.absoluteString)")
                    }
                }
                HStack {
                    TextField("New relay", text: $address, prompt: Text("wss://relay.example.com"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder).onSubmit(add)
                    Button("Add Relay", action: add).disabled(address.isEmpty)
                }
                if let relayError { Text(relayError).font(.caption).foregroundStyle(.red) }
            }
            Section("General") {
                Toggle("Launch at Login", isOn: Binding(get: { login }, set: updateLogin))
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.secondary) }
                Toggle("Publish Sound", isOn: $sound)
                    .onChange(of: sound) { _, value in services.preferences.playSound = value }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 560)
        .task {
            for await snapshot in await services.relayPool.statusUpdates() {
                states = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.url, $0.state) })
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = LaunchAtLogin.isEnabled
            if login { loginError = nil }
        }
        .sheet(isPresented: $showingKey) {
            SetupView(mode: services.account == .missing ? .initial : .replace, services: services) {
                showingKey = false
            }
        }
    }

    private func updateLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            loginError = SMAppService.mainApp.status == .requiresApproval
                ? "Approve NostrBar in System Settings → Login Items." : nil
        } catch { loginError = "Couldn’t update the login item." }
        login = LaunchAtLogin.isEnabled
    }

    private func add() {
        guard let url = RelayURLNormalizer.normalize(address) else {
            relayError = "Use wss://host or wss://host/path without credentials, query or fragment."
            return
        }
        guard !services.relays.contains(url) else { relayError = "Already in the list."; return }
        services.setDestinations(services.relays + [url])
        address = ""
        relayError = nil
    }
}
