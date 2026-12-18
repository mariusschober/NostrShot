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
    @Published var text: String {
        didSet { scheduleDraftSave() }
    }
    @Published private(set) var isListening = false
    /// Incremented every time the composer becomes visible; drives refocusing.
    @Published private(set) var focusToken = 0
    /// Restore the selection on focus without resetting it on each keypress.
    @Published private(set) var requestedSelection = NSRange(location: 0, length: 0)
    private struct Edit {
        let text: String
        let selection: NSRange
    }
    private var beforeSpeech: Edit?
    weak var editor: ComposerTextView?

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
        text = services.notes.state.draft
        selection.location = max(0, min(services.notes.state.cursor, services.notes.state.draft.utf16.count))
        requestedSelection = selection
        panel = ComposerPanel(content: NSView())
        super.init()
        let hosting = NSHostingView(rootView: ComposerView(controller: self))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: AppConstants.composerSize)
        panel.contentView = hosting
        panel.setContentSize(AppConstants.composerSize)
        panel.onResignKey = { [weak self] in self?.handleResignKey() }
    }

    // MARK: - Visibility

    func showOrFocus(prefill: String? = nil) {
        if !isVisible {
            positionOnActiveScreen()
            phase = .idle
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
        requestedSelection = selection
        focusToken += 1
        installKeyMonitor()
        bringToFront()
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
        selection = range
        scheduleDraftSave()
    }

    func hide() {
        guard !isClosing else { return }
        isClosing = true
        stopDictation()
        flushDraftSave()
        removeKeyMonitor()
        if isVisible { panel.orderOut(nil) }
        isClosing = false
    }

    private func bringToFront() {
        if NSApp.isHidden { NSApp.unhide(nil) }
        // The modern activate() refuses to steal focus unless called within a
        // user-interaction context; launchers and palettes have relied on
        // ignoringOtherApps for this exact scenario for years.
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if !panel.isVisible {
            // Background accessory apps sometimes have orderFront ignored.
            panel.orderFrontRegardless()
            panel.makeKey()
        }
    }

    private func handleResignKey() {
        guard !isClosing else { return }
        hide()
    }

    private func scheduleDraftSave() {
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) }
            catch { return }
            self?.flushDraftSave()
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
        panel.setFrameOrigin(origin)
    }

    // MARK: - Publishing

    func publish() {
        guard !services.signing, !services.replacingKey else { return }
        stopDictation()
        let original = text
        let body = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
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
                selection = NSRange(location: 0, length: 0)
                requestedSelection = selection
                editor?.breakUndoCoalescing()
                panel.undoManager?.removeAllActions()
                text = ""
                phase = .idle
                hide()
                services.deliver(note)
            } catch NoteStore.Failure.duplicate {
                phase = .message("This note is already awaiting confirmation.")
            } catch {
                phase = .message("Couldn’t sign or save. Nothing was sent.")
            }
        }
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
        removeKeyMonitor()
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
