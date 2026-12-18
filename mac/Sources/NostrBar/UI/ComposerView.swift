import SwiftUI
import KeyboardShortcuts

/// The composer content: a quiet text surface with a minimal footer.
/// Short text sits vertically balanced (Spotlight-style); long text fills the
/// surface and scrolls. During dictation the footer shows a recording cue.
struct ComposerView: View {
    @ObservedObject var controller: ComposerController
    @ObservedObject private var services: AppServices
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(controller: ComposerController) {
        self.controller = controller
        services = controller.services
    }

    var body: some View {
        VStack(spacing: 0) {
            ComposerTextEditor(
                text: $controller.text,
                focusToken: controller.focusToken,
                requestedSelection: controller.requestedSelection,
                onReady: { [weak controller] in controller?.editor = $0 },
                onSelectionChange: controller.selectionChanged,
                readOnly: controller.isListening || services.signing || services.notes.unreadable,
                trackingSpeech: controller.isListening
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .accessibilityLabel("New post")
            .accessibilityHint("Write a note to publish to Nostr")

            footer
        }
        .background(
            VisualEffectBackground()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 8) {
            if controller.isListening {
                RecordingDot(reduceMotion: reduceMotion)
                Text("Listening…")
                Button("Stop") { controller.stopDictation() }
                if let shortcut = KeyboardShortcuts.getShortcut(for: .startDictation) {
                    Text(shortcut.description).foregroundStyle(.secondary)
                }
            } else if let error = services.recoveryError {
                Text(error)
            } else if case .speechError(let message) = controller.phase {
                Text(message).lineLimit(2).help(message)
                Button("Retry Dictation") { controller.startDictation() }
                    .fixedSize()
            } else if services.relays.isEmpty {
                Text("Add a relay in Settings to publish.")
            } else if services.account.publicKey == nil {
                Text(services.account.label)
                if services.account != .loading {
                    Button("Settings…") { services.openSettings?() }
                }
            } else if case .message(let message) = controller.phase {
                Text(message).lineLimit(2)
            } else if services.unconfirmed.contains(where: { !services.sending.contains($0.id) }) {
                Text("Check unconfirmed notes in the menu.")
            }
            Spacer(minLength: 4)
            Button { controller.publish() } label: {
                HStack(spacing: 6) {
                    Text("Publish")
                    Text("⌘↩").foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            .buttonStyle(.borderless)
            .accessibilityLabel("Publish note")
            .help("Publish to the configured relays (⌘Return)")
            .disabled(services.signing || services.replacingKey || services.relays.isEmpty ||
                      services.account.publicKey == nil || services.notes.unreadable ||
                      controller.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: controller.isListening)
    }
}

/// Small pulsing red dot indicating active dictation.
private struct RecordingDot: View {
    let reduceMotion: Bool
    @State private var visible = true

    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 7, height: 7)
            .opacity(visible ? 1 : 0.25)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                    visible = false
                }
            }
            .accessibilityLabel("Recording")
    }
}
