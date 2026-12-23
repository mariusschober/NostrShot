import KeyboardShortcuts
import SwiftUI

/// The first minute: become someone on Nostr, or bring the key you have.
struct SetupView: View {
    enum Mode { case initial, replace }
    enum Step: Equatable {
        case welcome, create, enter, confirm(String), done

        /// For the packaged gallery.
        static let samples: [(name: String, value: Step)] = [
            ("1-welcome", .welcome), ("2-create", .create), ("3-enter", .enter),
            ("4-confirm", .confirm("npub1" + String(repeating: "sample7", count: 8) + "me")), ("5-done", .done),
        ]
    }

    let mode: Mode
    @ObservedObject var services: AppServices
    var onDone: () -> Void
    @State private var step: Step
    @State private var lit = false
    @State private var fresh: KeyManager.NewIdentity?
    @State private var saved = false
    @State private var typedKey = ""
    /// The clipboard's state when the key was pasted, so it can be emptied afterwards.
    @State private var pasted: Int?
    @State private var problem: String?
    @State private var busy = false
    @Environment(\.accessibilityReduceMotion) private var still

    init(mode: Mode, services: AppServices, step: Step = .welcome, onDone: @escaping () -> Void) {
        self.mode = mode
        self.services = services
        self.onDone = onDone
        _step = State(initialValue: step)
    }

    var body: some View {
        VStack(spacing: 0) {
            Lights(levels: Array(repeating: lit ? 1 : 0, count: 5), extended: lit)
                .frame(width: markSize, height: markSize)
                .padding(.bottom, 20)
                .accessibilityHidden(true)
            content
            if let problem {
                Text(problem).font(.callout).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.7))
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 44).padding(.vertical, 34)
        .frame(width: 480, height: 500)
        .foregroundStyle(.white)
        .background(ShotStyle.night)
        .background(PrivateWindow())
        .environment(\.colorScheme, .dark)
        .tint(ShotStyle.violet)
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .task {
            // One point first. Then the lights go out to the world.
            try? await Task.sleep(for: .milliseconds(still ? 0 : 420))
            lit = true
            if step == .create, fresh == nil { create() }
        }
    }

    private var markSize: CGFloat { step == .welcome || step == .done ? 132 : 74 }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            title(mode == .initial ? "Nostr Shot" : "Use another identity",
                  mode == .initial ? "Think it. Shoot it.\nIt lands on every relay you choose."
                    : "Your current key leaves this app. Make sure you have a backup of it.")
            Spacer()
            VStack(spacing: 12) {
                Button("Create a New Identity", action: create).buttonStyle(ShotButton(height: 46))
                Button("I Already Have a Key") { go(.enter) }.buttonStyle(NightButton())
                if mode == .replace { Button("Cancel", action: onDone).buttonStyle(.plain).opacity(0.7).padding(.top, 4) }
            }
        case .create:
            title("This is you", "No account, no email. This key is your identity. Whoever has it is you, and nobody can reset it.")
            Spacer(minLength: 16)
            if let fresh {
                SecretField(nsec: fresh.nsec).multilineTextAlignment(.leading)
                Toggle("I saved it in my password manager", isOn: $saved)
                    .toggleStyle(.checkbox).padding(.top, 14)
            }
            Spacer(minLength: 16)
            steps(back: .welcome) {
                Button("Start Posting") { store(fresh?.nsec ?? "") }.buttonStyle(ShotButton(height: 42)).disabled(!saved)
            }
        case .enter:
            title("Bring your key", "It is sealed to this Mac and never leaves it.")
            Spacer(minLength: 16)
            SecureField("", text: $typedKey, prompt: Text("nsec1…"))
                .textFieldStyle(.plain).font(.system(.title3, design: .monospaced))
                .padding(14).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("Private key")
                .onChange(of: typedKey) { old, new in
                    if new.count - old.count > 20 { pasted = NSPasteboard.general.changeCount }
                }
                .onSubmit(check)
            Spacer(minLength: 16)
            steps(back: .welcome) {
                Button("Continue", action: check).buttonStyle(ShotButton(height: 42)).disabled(typedKey.isEmpty)
            }
        case .confirm(let npub):
            title("Is this you?", "Your posts will carry this public name.")
            Spacer(minLength: 16)
            KeyText(key: npub).font(.system(.callout, design: .monospaced))
                .padding(14).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Spacer(minLength: 16)
            steps(back: .enter) {
                Button("Yes, That’s Me") { store(typedKey) }.buttonStyle(ShotButton(height: 42))
            }
        case .done:
            title("You’re out there", "Press \(shortcut) in any app, write, and press ⌘↩.")
            Spacer()
            Button("Got It", action: onDone).buttonStyle(ShotButton(height: 46)).keyboardShortcut(.defaultAction)
        }
    }

    private var shortcut: String { KeyboardShortcuts.getShortcut(for: .newPost)?.description ?? "the menu bar icon" }

    private func title(_ title: String, _ text: String) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.system(size: 30, weight: .bold))
            Text(text).font(.system(size: 15)).foregroundStyle(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func steps(back: Step, @ViewBuilder forward: () -> some View) -> some View {
        HStack {
            Button("Back") { go(back) }.buttonStyle(.plain).opacity(0.75).keyboardShortcut(.cancelAction)
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            forward()
        }
    }

    private func go(_ next: Step) {
        problem = nil
        if next == .welcome { fresh = nil; saved = false; typedKey = "" }
        withAnimation(still ? nil : .easeOut(duration: 0.2)) { step = next }
    }

    // MARK: - Keys

    private func create() {
        Task {
            do { fresh = try await services.keyManager.create(); go(.create) }
            catch { problem = "This Mac couldn’t make a key. Please try again." }
        }
    }

    private func check() {
        guard !typedKey.isEmpty else { return }
        Task {
            do { go(.confirm(try await services.keyManager.preview(typedKey))) }
            catch { problem = (error as? KeyManager.ImportError)?.userMessage ?? "Couldn’t read this key." }
        }
    }

    private func store(_ key: String) {
        guard !busy, !services.changingIdentityBlocked, !services.replacingKey else { return }
        busy = true
        services.replacingKey = true
        problem = nil
        Task {
            defer { busy = false; services.replacingKey = false }
            do {
                try await services.keyManager.confirmChange("replace your key")
                try await services.keyManager.importKey(key)
                Clipboard.clear(ifStill: pasted)
                typedKey = ""
                fresh = nil
                await services.reloadAccount()
                services.resetReceipt()
                if mode == .initial { go(.done) } else { onDone() }
            } catch KeyManager.KeyFailure.declined {
                problem = "Nothing was changed."
            } catch {
                problem = (error as? KeyManager.ImportError)?.userMessage ?? "Couldn’t store this key."
            }
        }
    }
}

private struct NightButton: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 21).frame(height: 46)
            .background(.white.opacity(configuration.isPressed ? 0.24 : hovering ? 0.18 : 0.12), in: Capsule())
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}

extension KeyManager.ImportError {
    var userMessage: String {
        switch self {
        case .invalidKey(let message): message
        case .keychainFailure: "Your Keychain didn’t accept the key. Nothing was changed."
        }
    }
}
