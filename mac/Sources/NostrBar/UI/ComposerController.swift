import AppKit
import SwiftUI

/// Keep editing synchronous. A signed event must reach local storage before
/// the editor clears, and delivery never writes into a later draft.
@MainActor
final class ComposerController: NSObject, ObservableObject {
    enum Phase: Equatable {
        case idle
        case speechError(String)
        case message(String)
    }

    @Published private(set) var phase: Phase = .idle
    // Native typing already updated NSTextView. Refresh SwiftUI only when the
    // action changes state. External edits still need a native editor sync.
    private var draft: String
    private(set) var hasBody: Bool
    var text: String {
        get { draft }
        set { replaceText(newValue, fromEditor: false) }
    }

    private static func hasContent(_ value: String) -> Bool {
        value.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
    }

    func userTyped(_ value: String) {
        replaceText(value, fromEditor: true)
    }

    private func replaceText(_ value: String, fromEditor: Bool) {
        let hasContent = Self.hasContent(value)
        if !fromEditor || hasContent != hasBody { objectWillChange.send() }
        draft = value
        hasBody = hasContent
        scheduleDraftSave()
    }
    @Published private(set) var isListening = false
    /// An external edit needs to restore the requested selection on the next render.
    @Published private(set) var focusToken = 0
    /// Restore the selection on focus without resetting it on each keypress.
    @Published private(set) var requestedSelection = NSRange(location: 0, length: 0)
    private struct Edit {
        let text: String
        let selection: NSRange
    }
    private var beforeSpeech: Edit?
    weak var editor: ComposerTextView?

    static let imageLimit = 8
    @Published private(set) var images: [LocalImage]
    @Published private(set) var preparing = false
    private var queue: [ImageInput] = []
    private var choosing = false
    let services: AppServices
    private let panel: ComposerPanel
    private var keyMonitor: Any?
    private var selection = NSRange(location: 0, length: 0)
    private var speechTask: Task<Void, Never>?
    private var insertion: DraftInsertion?
    private var isClosing = false
    private var draftSaveTask: Task<Void, Never>?
    private let dictation: DictationController

    /// Called when a publish attempt reveals there is no configured identity.
    var onNeedsSetup: (() -> Void)?

    var isVisible: Bool { panel.isVisible }

    init(services: AppServices, dictation: DictationController = DictationController()) {
        self.dictation = dictation
        self.services = services
        images = services.notes.state.images ?? []
        draft = services.notes.state.draft
        hasBody = Self.hasContent(services.notes.state.draft)
        selection.location = max(0, min(services.notes.state.cursor, services.notes.state.draft.utf16.count))
        requestedSelection = selection
        panel = ComposerPanel(content: NSView())
        super.init()
        let hosting = NSHostingView(rootView: ComposerView(controller: self))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: AppConstants.composerSize)
        panel.contentView = hosting
        panel.setContentSize(AppConstants.composerSize)
        panel.hasImages = !images.isEmpty
        panel.onImages = { [weak self] in self?.attach($0) }
        panel.onResignKey = { [weak self] in self?.handleResignKey() }
    }

    // Build the native editor once during idle time, without ordering a window
    // or activating the application. No keyboard focus is taken from other apps.
    func prepareEditor() {
        guard !isVisible, editor == nil else { return }
        positionOnActiveScreen()
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.initialFirstResponder = editor
        // Prepare the backing store without making the panel key or visible.
        // Recheck the screen on every real invocation in case the mouse moved.
        panel.display()
    }

    // MARK: - Visibility

    func showOrFocus(prefill: String? = nil) {
        if !isVisible {
            positionOnActiveScreen()
            if phase != .idle { phase = .idle }
        }
        if let prefill, !services.signing, !services.notes.unreadable {
            stopDictation()
            let previous = Edit(text: text, selection: selection)
            // A selection hidden by switching to another app is not a visible
            // replacement target. Keep the existing words when capturing.
            let target = isVisible ? selection : NSRange(location: NSMaxRange(selection), length: 0)
            var edit = DraftInsertion(text: text, selection: target)
            text = edit.update(prefill)
            selection = NSRange(location: edit.caret, length: 0)
            remember(previous, name: "Capture")
            phase = .idle
        }
        // The reused NSTextView already owns the selection during ordinary
        // reopens. Only external changes require a SwiftUI selection update.
        if prefill != nil || editor == nil || editor?.string != text || editor?.selectedRange() != selection {
            if requestedSelection != selection { requestedSelection = selection }
            focusToken += 1
        }
        installKeyMonitor()
        bringToFront()
        if let editor, panel.firstResponder !== editor { panel.makeFirstResponder(editor) }
    }

    // External edits bypass NSTextView typing. Give each capture or entire
    // dictation session one reversible step in the same native undo stack.
    private func remember(_ previous: Edit, name: String) {
        guard previous.text != text, let manager = panel.undoManager else { return }
        editor?.breakUndoCoalescing()
        manager.registerUndo(withTarget: self) { controller in
            let inverse = Edit(text: controller.text, selection: controller.selection)
            controller.text = previous.text
            controller.selection = previous.selection
            controller.requestedSelection = previous.selection
            controller.focusToken += 1
            controller.remember(inverse, name: name)
        }
        manager.setActionName(name)
    }

    func selectionChanged(_ range: NSRange) {
        guard isVisible, !isListening, !isClosing, !services.signing else { return }
        guard range != selection else { return }
        let moved = selection.location != range.location
        selection = range
        if moved { scheduleDraftSave() }
    }

    func hide() {
        guard !isClosing else { return }
        isClosing = true
        stopDictation()
        removeKeyMonitor()
        if isVisible { panel.orderOut(nil) }
        flushDraftSave()
        isClosing = false
    }

    private func bringToFront() {
        if NSApp.isHidden { NSApp.unhide(nil) }
        // The modern activate() refuses to steal focus unless called within a
        // user-interaction context; launchers and palettes have relied on
        // ignoringOtherApps for this exact scenario for years.
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        panel.makeKeyAndOrderFront(nil)
        if !panel.isVisible {
            // Background accessory apps sometimes have orderFront ignored.
            panel.orderFrontRegardless()
            panel.makeKey()
        }
    }

    private func handleResignKey() {
        guard !isClosing, !choosing else { return }
        hide()
    }

    private var saveDeadline = ContinuousClock.now
    private func scheduleDraftSave() {
        // Cursor and text notifications often arrive together. One sleeper per
        // burst keeps the original 200 ms debounce without task churn per key.
        saveDeadline = .now + .milliseconds(200)
        guard draftSaveTask == nil else { return }
        draftSaveTask = Task { [weak self] in
            while let deadline = self?.saveDeadline, deadline > .now {
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
            }
            if !Task.isCancelled { self?.flushDraftSave() }
        }
    }

    func flushDraftSave() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        services.saveDraft(text, cursor: selection.location)
    }

    /// Opens centered on the screen the user is working on (screen with mouse).
    private func positionOnActiveScreen() {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }

        let size = panel.frame.size
        let origin = CGPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2
        )
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    // MARK: - Publishing

    func publish() {
        guard !services.signing, !services.replacingKey, !preparing, !choosing else { return }
        stopDictation()
        let original = text
        let body = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty || !images.isEmpty else { return }
        let targets = services.relays
        guard !targets.isEmpty else { return }
        guard let author = services.account.publicKey, !author.isEmpty else {
            if services.account == .missing { onNeedsSetup?() }
            return
        }

        // Flush only if text has not yet reached disk. The signed event replaces
        // this draft atomically so a crash on either side leaves a recovery copy.
        if services.notes.state.draft != original { flushDraftSave() }
        guard !services.notes.unreadable, services.notes.state.draft == original else { return }
        if !images.isEmpty {
            guard NostrEventFactory.validImageCaption(original) else {
                phase = .message("Remove control characters from the caption.")
                return
            }
            guard let server = services.blossomServer else {
                phase = .message("Set a valid Blossom server in Settings.")
                return
            }
            let post = ImagePost(id: UUID(), caption: original, images: images, author: author,
                                 server: server, destinations: targets, created: Date())
            do {
                try services.notes.stage(post)
                clearEditor()
                services.startUpload(post)
            } catch { phase = .message("Couldn’t save images. Nothing was sent.") }
            return
        }
        services.signing = true
        Task {
            defer { services.signing = false }
            do {
                let event = try await services.keyManager.signNote(content: body)
                guard text == original, author == event.pubkey, author == services.account.publicKey,
                      !services.replacingKey, services.relays == targets else {
                    phase = .message("Draft or settings changed. Review before publishing.")
                    return
                }
                let note = PendingNote(event: event, destinations: targets)
                try services.notes.enqueue(note)
                clearEditor()
                services.deliver(note)
            } catch NoteStore.Failure.duplicate {
                phase = .message("This note is already awaiting confirmation.")
            } catch {
                phase = .message("Couldn’t sign or save. Nothing was sent.")
            }
        }
    }

    private func clearEditor() {
        selection = NSRange(location: 0, length: 0)
        requestedSelection = selection
        editor?.breakUndoCoalescing()
        panel.undoManager?.removeAllActions()
        text = ""
        images = []
        panel.hasImages = false
        phase = .idle
        hide()
    }

    // MARK: - Images

    func chooseImages() {
        guard !choosing, !services.signing, !services.notes.unreadable else { return }
        stopDictation()
        choosing = true
        let picker = NSOpenPanel()
        picker.allowedContentTypes = ImageIntake.types
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.prompt = "Attach"
        picker.beginSheetModal(for: panel) { [weak self] result in
            guard let self else { return }
            self.choosing = false
            if result == .OK { self.attach(picker.urls.map(ImageInput.file)) }
            self.panel.makeFirstResponder(self.editor)
        }
    }

    func attach(_ inputs: [ImageInput]) {
        guard !inputs.isEmpty, !services.signing, !services.notes.unreadable else { return }
        guard images.count + queue.count + inputs.count <= Self.imageLimit else {
            phase = .message("Attach up to eight images at a time.")
            return
        }
        stopDictation()
        queue.append(contentsOf: inputs)
        guard !preparing else { return }
        preparing = true
        phase = .idle
        let files = services.notes.files
        Task {
            defer { preparing = false }
            while let input = queue.first {
                do {
                    let local = try await Task.detached(priority: .userInitiated) {
                        try files.store(ImagePreparation.prepare(input))
                    }.value
                    if images.contains(where: { $0.image.id == local.image.id }) {
                        files.remove([local])
                        phase = .message("Image already attached.")
                    } else {
                        do { try updateImages(images + [local]) }
                        catch { files.remove([local]); throw error }
                    }
                } catch {
                    phase = .message((error as? ImagePreparation.Failure)?.errorDescription ?? "Couldn’t save the image.")
                }
                queue.removeFirst()
            }
        }
    }

    private func updateImages(_ value: [LocalImage]) throws {
        try services.notes.setImages(value)
        images = value
        panel.hasImages = !images.isEmpty
    }

    func removeImage(_ item: LocalImage) {
        guard !services.signing, images.contains(item) else { return }
        do {
            try updateImages(images.filter { $0.id != item.id })
            services.notes.files.remove([item])
            phase = .idle
            panel.makeFirstResponder(editor)
        } catch { phase = .message("Couldn’t update the draft.") }
    }

    var canRestoreImages: Bool {
        text.isEmpty && images.isEmpty && !preparing && !choosing && !isListening && !services.signing
    }

    func recover(_ post: ImagePost, discard: Bool) {
        guard !services.uploading.contains(post.id), discard || canRestoreImages else { return }
        do {
            if !discard { flushDraftSave() }
            try services.notes.finish(post, restore: !discard)
            services.imagePosts = services.notes.state.uploads ?? []
            services.uploadFailures[post.id] = nil
            services.onStatusChanged?()
            if !discard {
                panel.undoManager?.removeAllActions()
                text = post.caption
                selection = NSRange(location: text.utf16.count, length: 0)
                images = post.images
                panel.hasImages = true
                showOrFocus()
            }
        } catch { services.recoveryError = "Couldn’t update the saved image post." }
    }

    // MARK: - Dictation

    func startDictation() {
        if isListening { stopDictation(); return }
        guard !services.signing, !services.notes.unreadable else { return }
        if !isVisible { showOrFocus() }
        guard isVisible else { return }
        beforeSpeech = Edit(text: text, selection: selection)
        insertion = DraftInsertion(text: text, selection: selection)
        dictation.onUpdate = { [weak self] transcript in
            guard let self, self.isListening, self.isVisible,
                  let revised = self.insertion?.update(transcript), let caret = self.insertion?.caret else { return }
            self.text = revised
            self.selection = NSRange(location: caret, length: 0)
            self.requestedSelection = self.selection
        }
        dictation.onUnavailable = { [weak self] message in
            guard let self, self.isListening else { return }
            self.stopDictation()
            self.phase = .speechError(message)
        }
        dictation.onFinished = { [weak self] in self?.stopDictation() }
        phase = .idle
        isListening = true
        speechTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.isListening, self.isVisible else { return }
            await self.dictation.start()
        }
    }

    func stopDictation() {
        guard isListening else { return }
        isListening = false
        speechTask?.cancel()
        speechTask = nil
        dictation.stop()
        insertion = nil
        if let beforeSpeech { remember(beforeSpeech, name: "Dictation") }
        beforeSpeech = nil
        requestedSelection = selection
        focusToken += 1
    }

    // MARK: - Key handling

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKeyEvent(event) ?? event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        guard panel.isKeyWindow, event.window === panel else { return event }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.shift, .capsLock])
        // Let the input method finish composing before interpreting Return or Escape.
        if editor?.hasMarkedText() == true { return event }
        if modifiers == [.command], !event.modifierFlags.contains(.shift),
           event.charactersIgnoringModifiers?.lowercased() == "o" {
            chooseImages()
            return nil
        }
        if event.keyCode == 36, modifiers == [.command], !event.modifierFlags.contains(.shift) { // ⌘Return
            publish()
            return nil
        }
        if (isListening || services.signing || services.notes.unreadable),
           modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "z" { return nil }
        if event.keyCode == 53, modifiers.isEmpty { // Escape
            stopDictation()
            hide()
            return nil
        }
        return event
    }
}
