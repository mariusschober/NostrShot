import KeyboardShortcuts
import SwiftUI

/// Your words, and one line of quiet controls below them.
struct ComposerView: View {
    @ObservedObject var controller: ComposerController
    @ObservedObject private var services: AppServices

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
            .padding(.horizontal, 20)
            .padding(.bottom, ComposerGeometry.textBottom)
            .accessibilityLabel("New post")
            .accessibilityHint("Write a note to publish to Nostr")

            if !controller.images.isEmpty { attachments }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var attachments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(controller.images) { item in
                    AttachmentTile(item: item, files: services.notes.files) { controller.removeImage(item) }
                }
            }
            .padding(.horizontal, 22)
        }
        .frame(height: ComposerGeometry.images)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            tools
            status
            Spacer(minLength: 0)
            publish
        }
        .lineLimit(1)
        .font(.system(size: 13))
        .padding(.leading, 12)
        .padding(.trailing, 11)
        .frame(height: ComposerGeometry.footer)
    }

    private var tools: some View {
        HStack(spacing: 0) {
            Button(action: controller.chooseImages) { Image(systemName: "photo") }
                .disabled(controller.images.count >= ComposerController.imageLimit || services.notes.unreadable)
                .accessibilityLabel("Attach images").help("Attach images (⌘O)")
            Button(action: controller.startDictation) {
                Image(systemName: controller.isListening ? "stop.fill" : "mic")
                    .foregroundStyle(controller.isListening ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
            }
            .disabled(services.notes.unreadable)
            .accessibilityLabel(controller.isListening ? "Stop dictation" : "Dictate")
            .help(controller.isListening ? "Stop dictation" : "Dictate. Your voice stays on this Mac.")
            Button { services.openSettings?(.you) } label: { Image(systemName: "gearshape") }
                .accessibilityLabel("Settings").help("Settings (⌘,)")
        }
        .buttonStyle(QuietButton())
        .disabled(services.signing)
    }

    @ViewBuilder private var status: some View {
        if controller.isListening {
            VoiceLights(voice: controller.voice)
            Text("Listening")
            if let shortcut = KeyboardShortcuts.getShortcut(for: .startDictation) {
                Text(shortcut.description).foregroundStyle(.soft)
            }
        } else if controller.preparing {
            ProgressView().controlSize(.small)
            Text("Preparing images…").foregroundStyle(.soft)
        } else if controller.approving {
            Text("Confirm it’s you").foregroundStyle(.soft)
        } else if let error = services.recoveryError {
            notice(error)
        } else if controller.phase == .keyInText {
            notice("That’s a private key. It stays out of your draft.")
            Button("Remove It", action: controller.removeKeyFromText).fixedSize()
        } else if case .speechError(let message) = controller.phase {
            notice(message)
            Button("Try Again", action: controller.startDictation).fixedSize()
        } else if services.account.publicKey == nil {
            Text(services.account.label).foregroundStyle(.soft)
            if services.account != .loading {
                Button("Set Up…") { services.openSettings?(.you) }
            }
        } else if !services.keyOpens {
            Text("This Mac can’t open your key.").foregroundStyle(.soft)
            Button("Settings…") { services.openSettings?(.you) }
        } else if services.relays.isEmpty {
            Text("Add a relay to publish.").foregroundStyle(.soft)
            Button("Relays…") { services.openSettings?(.relays) }
        } else if case .message(let message) = controller.phase {
            notice(message)
        } else if !controller.images.isEmpty, services.blossomServer == nil {
            Text("Images need a server.").foregroundStyle(.soft)
            Button("Choose…") { services.openSettings?(.relays) }
        } else if services.hasUnsent {
            Label("Something wasn’t sent. See the menu bar.", systemImage: "exclamationmark.circle")
                .foregroundStyle(.soft)
        } else {
            RelayStatus(relays: services.relays, lights: services.relayLights,
                        images: controller.images.isEmpty ? nil : services.blossomServer) {
                services.openSettings?(.relays)
            }
        }
    }

    private func notice(_ message: String) -> some View {
        Text(message).lineLimit(2).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).help(message)
    }

    private var isReady: Bool {
        !services.signing && !services.replacingKey && !services.relays.isEmpty && services.account.publicKey != nil
            && !services.notes.unreadable && !controller.preparing && controller.phase != .keyInText
            && (controller.images.isEmpty ? controller.hasBody : services.blossomServer != nil)
    }

    private var publish: some View {
        Button(action: controller.publish) {
            HStack(spacing: 7) {
                Text("Publish")
                Text("⌘↩").font(.system(size: 12, weight: .medium)).opacity(0.7)
                Lights(levels: isReady ? [1, 1, 1] : [0, 0, 0], extended: isReady, tone: .white, small: true)
                    .frame(width: 18, height: 18)
                    .opacity(isReady ? 1 : 0.6)
            }
        }
        .buttonStyle(ShotButton())
        .fixedSize()
        .disabled(!isReady)
        .accessibilityLabel("Publish note")
        .help("Post to your relays (⌘Return)")
    }
}

/// One light for each relay. It lights up as soon as that relay is connected.
private struct RelayStatus: View {
    let relays: [URL]
    @ObservedObject var lights: RelayLights
    let images: URL?
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 7) {
                Lights(levels: lights.levels(for: relays), small: true).frame(width: 25, height: 25)
                Text(label).foregroundStyle(.soft).truncationMode(.middle)
            }
            .padding(.leading, 6).padding(.trailing, 11).frame(height: 34)
            .background(.primary.opacity(hovering ? 0.07 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(relays.map { ($0.host() ?? $0.absoluteString) + (lights.isLit($0) ? "" : " · not connected") }
            .joined(separator: "\n"))
        .accessibilityLabel(label + ". Relay settings")
    }

    private var label: String {
        if let host = images?.host() { return "Public · images on " + host }
        return "Public · " + (relays.count == 1 ? "1 relay" : "\(relays.count) relays")
    }
}

/// The same lights follow your voice while you dictate.
private struct VoiceLights: View {
    @ObservedObject var voice: VoiceLevel

    var body: some View {
        Lights(levels: (0..<5).map { index in
            max(0.12, min(1, voice.level * 1.9 - Float(abs(index - 2)) * 0.32))
        }, small: true)
        .frame(width: 25, height: 25)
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
                else { Image(systemName: "photo").foregroundStyle(.soft) }
            }
            .frame(width: 66, height: 62)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .help("\(item.image.width) × \(item.image.height) · " +
                  ByteCountFormatter.string(fromByteCount: Int64(item.image.byteCount), countStyle: .file))
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.7))
                    .font(.system(size: 16)).frame(width: 24, height: 24)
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
