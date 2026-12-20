import SwiftUI
import KeyboardShortcuts

/// The composer content: a quiet text surface with a minimal footer.
/// Short text sits vertically balanced (Spotlight-style); long text fills the
/// surface and scrolls. During dictation the footer shows a recording cue.
struct ComposerView: View {
    @Environment(\.colorScheme) private var scheme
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
                readText: { controller.text },
                onEdit: controller.userTyped,
                focusToken: controller.focusToken,
                requestedSelection: controller.requestedSelection,
                onReady: { [weak controller] in controller?.editor = $0 },
                onSelectionChange: controller.selectionChanged,
                readOnly: controller.isListening || services.signing || services.notes.unreadable,
                trackingSpeech: controller.isListening
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .accessibilityLabel("New post")
            .accessibilityHint("Write a note to publish to Nostr")

            if !controller.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(controller.images) { item in
                            AttachmentTile(item: item, files: services.notes.files) {
                                controller.removeImage(item)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(height: 70)
            }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ShotBackdrop())
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.09),
                    .white.opacity(0.24)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func tool(_ symbol: String, _ label: String, _ help: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                .frame(width: 32, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .help(help)
    }

    private var tools: some View {
        HStack(spacing: 1) {
            tool("photo", "Attach images", "Attach images (⌘O)", action: controller.chooseImages)
                .disabled(controller.images.count >= ComposerController.imageLimit || services.notes.unreadable)
            tool(controller.isListening ? "stop.fill" : "mic", controller.isListening ? "Stop dictation" : "Dictate",
                 controller.isListening ? "Stop dictation" : "Dictate on this Mac", action: controller.startDictation)
                .foregroundStyle(controller.isListening ? Color.red : (scheme == .dark ? Color.white : ShotStyle.ink).opacity(0.82))
                .disabled(services.notes.unreadable)
            tool("gearshape", "Settings", "Open Nostr Shot settings") { services.openSettings?() }
        }
        .disabled(services.signing)
        .padding(.horizontal, 5).padding(.vertical, 3)
        .background(.primary.opacity(0.075), in: Capsule())
        .shotGlass()
    }

    private var footer: some View {
        HStack(spacing: 13) {
            tools
            if controller.preparing {
                ProgressView().controlSize(.small)
                Text("Preparing images…")
            } else if controller.isListening {
                RecordingDot(reduceMotion: reduceMotion)
                Text("Listening…")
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
            } else if !controller.images.isEmpty {
                if let server = services.blossomServer {
                    Text("Public · " + server.absoluteString.dropFirst("https://".count))
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .help("Publish uploads to " + server.absoluteString)
                } else {
                    Text("Set a Blossom server in Settings.")
                }
            } else if services.imagePosts.contains(where: { !services.uploading.contains($0.id) }) {
                Text("Review unsent images in the menu.")
            } else if services.unconfirmed.contains(where: { !services.sending.contains($0.id) }) {
                Text("Check unconfirmed notes in the menu.")
            } else {
                Label(services.relays.count == 1 ? "Public · 1 relay" : "Public · \(services.relays.count) relays",
                      systemImage: "globe")
                    .foregroundStyle(.secondary)
                    .help(services.account.label)
            }
            Spacer(minLength: 0)
            Button { controller.publish() } label: {
                HStack(spacing: 6) {
                    if services.signing {
                        ProgressView().controlSize(.small)
                        Text("Signing…")
                    } else {
                        Text("Publish")
                        ShotGlyph().fill().frame(width: 16, height: 16)
                        Text("⌘↩").opacity(0.84).font(.system(size: 12, weight: .medium))
                    }
                }
                .font(.system(size: 14, weight: .semibold))
                .frame(minWidth: 108, minHeight: 28)
            }
            .buttonStyle(ShotPublishButton())
            .fixedSize()
            .accessibilityLabel("Publish note")
            .help("Publish to the configured relays (⌘Return)")
            .disabled(services.signing || services.replacingKey || services.relays.isEmpty ||
                      services.account.publicKey == nil || services.notes.unreadable ||
                      controller.preparing ||
                      (!controller.images.isEmpty && services.blossomServer == nil) ||
                      (controller.images.isEmpty && !controller.hasBody))
        }
        .lineLimit(2)
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.top, 5)
        .padding(.bottom, 12)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: controller.isListening)
    }
}

private struct ShotPublishButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(enabled ? Color.white : Color.primary.opacity(0.6))
            .padding(.horizontal, 14)
            .frame(height: 37)
            .background {
                if enabled {
                    Capsule().fill(LinearGradient(colors: [Color(red: 0.52, green: 0.39, blue: 1),
                        ShotStyle.violet, Color(red: 0.27, green: 0.19, blue: 0.84)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    Capsule().fill(ShotStyle.lilac.opacity(0.19))
                }
            }
            .overlay(Capsule().strokeBorder(.white.opacity(enabled ? 0.33 : 0.15)))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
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

private struct AttachmentTile: View {
    let item: LocalImage
    let files: ImageFiles
    let remove: () -> Void
    @State private var preview: NSImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let preview { Image(nsImage: preview).resizable().scaledToFill() }
                else { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
            .frame(width: 62, height: 58)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .help("\(item.image.width) × \(item.image.height) · " +
                  ByteCountFormatter.string(fromByteCount: Int64(item.image.byteCount), countStyle: .file))
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.75))
                    .font(.system(size: 16)).frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove image")
            .help("Remove image from draft")
        }
        .task(id: item.id) {
            let path = files.preview(item)
            let data = await Task.detached { try? Data(contentsOf: path) }.value
            if let data { preview = NSImage(data: data) }
        }
    }
}
