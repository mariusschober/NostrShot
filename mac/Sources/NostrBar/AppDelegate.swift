import AppKit
import KeyboardShortcuts

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let smoke = NostrBarApp.smoke
    lazy var services: AppServices = {
        guard smoke else { return AppServices() }
        return AppServices(preferences: Preferences(defaults: UserDefaults(suiteName: "NostrBar.Smoke")!), file: nil)
    }()

    private lazy var composer = ComposerController(services: services)
    private lazy var menuBar = MenuBarController(services: services)
    private lazy var settingsWindow = SettingsWindowController(services: services)
    private var setupWindow: SetupWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        EditingMenu.install()
        DispatchQueue.main.async { [weak self] in self?.composer.prepareEditor() }
        // Exercise the packaged UI without loading an identity or connecting to relays.
        if smoke {
            if NostrBarApp.isolatedCheck {
                let output = Bundle.main.bundleURL.deletingLastPathComponent()
                setenv("NOSTRBAR_SMOKE_OUTPUT", output.path, 1)
                freopen(output.appendingPathComponent("check.log").path, "w", stdout)
                setbuf(stdout, nil)
            }
            Task { await checkSettings() }
            return
        }
        menuBar.install()
        menuBar.onReviewUpload = { [weak self] in self?.reviewUpload($0) }
        menuBar.onReview = { [weak self] in self?.review($0) }
        services.openSettings = { [weak self] in self?.openSettings() }
        services.onStatusChanged = { [weak self] in self?.menuBar.refreshIcon() }
        menuBar.refreshIcon()
        menuBar.onNewPost = { [weak self] in self?.newPostRequested() }
        menuBar.onCaptureSelection = { [weak self] in self?.captureSelectionRequested() }
        menuBar.onDictate = { [weak self] in self?.dictationRequested() }
        menuBar.onCopyLastNoteLink = { [weak self] in self?.copyLastNoteLink() }
        menuBar.onSettings = { [weak self] in self?.openSettings() }

        KeyboardShortcuts.onKeyDown(for: .newPost) { [weak self] in
            self?.newPostRequested()
        }
        KeyboardShortcuts.onKeyDown(for: .captureSelection) { [weak self] in
            self?.captureSelectionRequested()
        }
        KeyboardShortcuts.onKeyDown(for: .startDictation) { [weak self] in
            self?.dictationRequested()
        }

        composer.onNeedsSetup = { [weak self] in
            self?.showSetup(mode: .initial)
        }

        services.networkMonitor.onBecameSatisfied = { [weak self] in
            guard let self else { return }
            let pool = self.services.relayPool
            Task { await pool.reconnectUnhealthy() }
        }

        // Waking from sleep can leave sockets half-dead even when the network
        // path looks unchanged.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pool = self.services.relayPool
                Task { await pool.reconnectUnhealthy() }
            }
        }

        services.relayPool.onAllRelaysDown = { [weak self] allDown in
            Task { @MainActor in
                self?.menuBar.setRelayHealth(allDown: allDown)
            }
        }

        // Development hook: NOSTRBAR_DEBUG_COMPOSER=1 opens the composer at launch.
        if ProcessInfo.processInfo.environment["NOSTRBAR_DEBUG_COMPOSER"] == "1" {
            composer.showOrFocus()
        }

        // Identity loads in the background; UI must never wait on Keychain.
        Task {
            await services.reloadAccount()
            menuBar.refreshIcon()
            if services.account == .missing { showSetup(mode: .initial) }
            else if services.account.publicKey == nil { openSettings() }
        }
    }

    private func checkSettings() async {
        func recorderCount(_ view: NSView) -> Int {
            if view is KeyboardShortcuts.RecorderCocoa { return 1 }
            return view.subviews.reduce(0) { $0 + recorderCount($1) }
        }
        // A test instance must never read the owner's Keychain or publish.
        services.account = .missing
        settingsWindow.window.ignoresMouseEvents = true
        let menu = NSMenu()
        menuBar.menuWillOpen(menu)
        guard menu.item(withTitle: "Copy Last Note Link")?.isEnabled == false,
              let settings = menu.item(withTitle: "Settings…"), let action = settings.action else { exit(EXIT_FAILURE) }
        menuBar.onSettings = { [weak self] in self?.openSettings() }
        for run in 1...2 {
            guard NSApp.sendAction(action, to: settings.target, from: settings) else { exit(EXIT_FAILURE) }
            try? await Task.sleep(for: .milliseconds(500))
            let window = settingsWindow.window
            guard window.isVisible, let content = window.contentView,
                  recorderCount(content) == 3 else { exit(EXIT_FAILURE) }
            if run == 1 { snapshot(content, name: "Settings") }
            window.close()
        }

        guard !composer.isVisible, composer.editor != nil, composer.editor?.window?.isKeyWindow == false
            else { print("Hidden editor preparation failed"); exit(EXIT_FAILURE) }
        print("Passed: Prepared editor without showing or activating the panel")
        // Use the ordinary empty editor without enabling a production identity.
        services.account = .ready(npub: "sample", hex: "")
        var times = [Double]()
        for attempt in 0...5 {
            let start = ProcessInfo.processInfo.systemUptime
            newPostRequested()
            while !(NSApp.keyWindow?.firstResponder is ComposerTextView) &&
                    ProcessInfo.processInfo.systemUptime - start < 1 {
                try? await Task.sleep(for: .milliseconds(1))
            }
            guard let editor = NSApp.keyWindow?.firstResponder as? ComposerTextView, editor.isEditable,
                  let content = editor.window?.contentView else { exit(EXIT_FAILURE) }
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            if attempt == 5 {
                try? await Task.sleep(for: .milliseconds(160))
                guard composer.isVisible else { exit(EXIT_FAILURE) }
                snapshot(content, name: "Composer")
                await checkEditing(editor)
                await checkImages()
            }
            composer.hide()
        }
        newPostRequested()
        guard let editor = composer.editor else { exit(EXIT_FAILURE) }
        try? await Task.sleep(for: .milliseconds(50))
        editor.selectAll(nil)
        var latencies = [Double]()
        for _ in 0..<64 {
            let start = ProcessInfo.processInfo.systemUptime
            editor.insertText("a", replacementRange: editor.selectedRange())
            editor.window?.contentView?.layoutSubtreeIfNeeded()
            latencies.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard composer.text == String(repeating: "a", count: 64) else { exit(EXIT_FAILURE) }
        latencies.sort()
        print("Insertion + synchronous layout ms, median and p95", latencies[32], latencies[60])
        composer.hide()
        print("Action to editable (ms), first then warm: \(times)")
        print("Settings opened twice with three shortcut recorders")
        NSApp.terminate(nil)
    }

    private func checkEditing(_ editor: ComposerTextView) async {
        func key(_ letter: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) {
            guard let window = editor.window, window.isKeyWindow,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: letter, charactersIgnoringModifiers: letter,
                    isARepeat: false, keyCode: code) else { exit(EXIT_FAILURE) }
            NSApp.sendEvent(event)
        }
        let sample = "First thought 🧭\nSecond thought"
        composer.text = "Good ideas often start as a question."
        try? await Task.sleep(for: .milliseconds(100))
        if let content = editor.window?.contentView {
            snapshot(content, name: "Writing")
            editor.window?.appearance = NSAppearance(named: .aqua)
            try? await Task.sleep(for: .milliseconds(140))
            snapshot(content, name: "Light")
            editor.window?.appearance = nil
        }
        // Start from a saved draft. Two insertText calls in a synthetic event
        // loop can otherwise share one undo group with the test setup.
        composer.text = sample
        let deadline = ContinuousClock.now + .seconds(1)
        while editor.string != sample && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        editor.setSelectedRange(NSRange(location: sample.utf16.count, length: 0))
        key("a", 0)
        func require(_ success: Bool, _ label: String) {
            guard success else {
                print("Editing check failed: \(label), lengths \(editor.string.utf16.count)/\(composer.text.utf16.count), selection \(editor.selectedRange()), undo \(editor.undoManager?.canUndo == true), redo \(editor.undoManager?.canRedo == true)")
                exit(EXIT_FAILURE)
            }
            print("Passed: \(label)")
        }
        let all = NSRange(location: 0, length: sample.utf16.count)
        require(editor.selectedRange() == all, "Select All across lines and emoji")
        for letter in ["x", "c", "v"] {
            let item = NSApp.mainMenu?.item(withTitle: "Edit")?.submenu?.items.first { $0.keyEquivalent == letter }
            guard let action = item?.action else { exit(EXIT_FAILURE) }
            require((NSApp.target(forAction: action) as? ComposerTextView) === editor, "Edit target for ⌘" + letter)
        }
        editor.insertText("Replacement", replacementRange: editor.selectedRange())
        try? await Task.sleep(for: .milliseconds(40))
        require(composer.text == "Replacement", "Replace selection")
        key("z", 6)
        try? await Task.sleep(for: .milliseconds(40))
        require(editor.string == sample && composer.text == sample, "Undo replacement")
        key("Z", 6, [.command, .shift])
        try? await Task.sleep(for: .milliseconds(40))
        require(editor.string == "Replacement" && composer.text == "Replacement", "Redo replacement")
        let partial = NSRange(location: 2, length: 5)
        editor.setSelectedRange(partial)
        composer.hide()
        newPostRequested()
        try? await Task.sleep(for: .milliseconds(50))
        require(editor.selectedRange() == partial, "Reopen selection")
        composer.showOrFocus(prefill: "🧭")
        try? await Task.sleep(for: .milliseconds(50))
        require(editor.string == "Re🧭ment", "Capture replaces only the selected range")
        key("z", 6)
        try? await Task.sleep(for: .milliseconds(50))
        require(editor.string == "Replacement" && editor.selectedRange() == partial, "Undo capture and restore selection")
        key("Z", 6, [.command, .shift])
        try? await Task.sleep(for: .milliseconds(50))
        require(editor.string == "Re🧭ment", "Redo capture")
        key("a", 0)
        let long = (1...35).map { "Line \($0)   •   a quick capture" }.joined(separator: "\n")
        editor.insertText(long, replacementRange: editor.selectedRange())
        try? await Task.sleep(for: .milliseconds(180))
        let height = editor.window?.frame.height ?? 0
        require(height > 300 && height <= 440 && editor.string == long, "Long draft expands and scrolls")
        if let content = editor.window?.contentView { snapshot(content, name: "Long") }
        key("a", 0)
        editor.insertText("Small again", replacementRange: editor.selectedRange())
        try? await Task.sleep(for: .milliseconds(150))
        require(editor.window?.frame.height == AppConstants.composerSize.height, "Return to compact size")
        key("\r", 36, [])
        try? await Task.sleep(for: .milliseconds(50))
        require(composer.isVisible && composer.text == "Small again\n", "Return inserts a newline")
        key("\u{1b}", 53, [])
        try? await Task.sleep(for: .milliseconds(50))
        require(!composer.isVisible && services.notes.state.draft == "Small again\n", "Escape saves without publishing")

    }

    /// Exercise the actual composer using an isolated pasteboard and generated
    /// pixels. Smoke mode has no author, never requests upload or signs a note.
    private func checkImages() async {
        newPostRequested()
        guard let editor = composer.editor, let window = editor.window else { exit(EXIT_FAILURE) }
        if CommandLine.arguments.contains("--check-picker") {
            try? await Task.sleep(for: .milliseconds(100))
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "o", charactersIgnoringModifiers: "o",
                    isARepeat: false, keyCode: 31) else { exit(EXIT_FAILURE) }
            NSApp.sendEvent(event)
            let end = ContinuousClock.now + .seconds(4)
            while window.attachedSheet == nil && ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard let picker = window.attachedSheet as? NSOpenPanel, picker.allowsMultipleSelection,
                  composer.isVisible else { print("Picker did not open"); exit(EXIT_FAILURE) }
            picker.cancel(nil)
            try? await Task.sleep(for: .milliseconds(500))
            guard composer.isVisible, window.attachedSheet == nil else { exit(EXIT_FAILURE) }
            print("Passed: ⌘O opens a multi-image picker and Cancel preserves composer")
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for color in [NSColor.systemTeal, NSColor.systemOrange] {
            let square = NSImage(size: NSSize(width: 80, height: 60))
            square.lockFocus()
            color.setFill()
            NSRect(x: 0, y: 0, width: 80, height: 60).fill()
            square.unlockFocus()
            board.clearContents()
            guard let data = square.tiffRepresentation, board.setData(data, forType: .tiff),
                  editor.receiveImages(from: board) else { exit(EXIT_FAILURE) }
        }
        let deadline = ContinuousClock.now + .seconds(4)
        while composer.preparing && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        try? await Task.sleep(for: .milliseconds(180))
        guard composer.images.count == 2, window.frame.height >= 210,
              let content = window.contentView else { print("Image preview failed"); exit(EXIT_FAILURE) }
        snapshot(content, name: "Images")
        for item in composer.images { composer.removeImage(item) }
        try? await Task.sleep(for: .milliseconds(120))
        guard composer.images.isEmpty, window.frame.height == AppConstants.composerSize.height,
              services.imagePosts.isEmpty else { exit(EXIT_FAILURE) }
        print("Passed: local image paste, preview, removal and compact sizing")
        composer.hide()
    }

    /// Optional test captures contain only the app’s isolated sample windows.
    private func snapshot(_ content: NSView, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["NOSTRBAR_SMOKE_OUTPUT"],
              let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let file = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
        try? bitmap.representation(using: .png, properties: [:])?.write(to: file, options: .withoutOverwriting)
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !smoke else { return }
        composer.stopDictation()
        composer.flushDraftSave()
        let pool = services.relayPool
        Task { await pool.shutdownAll() }
    }

    // MARK: - Actions

    func newPostRequested() {
        guard setupWindow == nil else { return }
        // Synchronous: must run within the hotkey's user-interaction context
        // so macOS grants us focus. Identity is checked at publish time.
        composer.showOrFocus()
    }

    private func captureSelectionRequested() {
        guard setupWindow == nil else { return }
        // Capture BEFORE activating our app: the selection belongs to the
        // currently frontmost application.
        let selected = SelectionCapture.capture()
        if selected == nil { _ = SelectionCapture.isTrusted(prompt: true) }
        composer.showOrFocus(prefill: selected)
    }

    private func dictationRequested() {
        guard setupWindow == nil else { return }
        composer.startDictation()
    }

    private func copyLastNoteLink() {
        guard let event = services.lastPublishedEvent,
              let link = Nip19.nevent(eventIDHex: event.id, authorHex: event.pubkey, kind: event.kind)
        else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
    }

    func openSettings() {
        if let setupWindow { setupWindow.show(); return }
        settingsWindow.show()
    }

    private func showSetup(mode: SetupView.Mode) {
        if setupWindow == nil {
            setupWindow = SetupWindowController(services: services, mode: mode) { [weak self] in
                guard let self else { return }
                self.setupWindow?.close()
                self.setupWindow = nil
                self.menuBar.refreshIcon()
            }
        }
        setupWindow?.show()
    }

    private func reviewUpload(_ post: ImagePost) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = services.uploadFailures[post.id] ?? "Image post interrupted"
        let available = composer.canRestoreImages
        let summary = "\(post.images.count) image(s) · \(post.server.absoluteString)\n" +
            String(post.caption.prefix(140))
        let guidance = available
            ? "Restore to review and publish using your current account, host and relays."
            : "Finish your current draft before restoring this post."
        alert.informativeText = summary + "\n\n" + guidance + " Some images may already be public."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Restore Draft").isEnabled = available
        alert.addButton(withTitle: "Discard…")
        switch alert.runModal() {
        case .alertSecondButtonReturn: composer.recover(post, discard: false)
        case .alertThirdButtonReturn:
            let confirm = NSAlert()
            confirm.messageText = "Discard this unsent draft and its local images?"
            confirm.informativeText = "Uploaded files will remain on the server."
            confirm.addButton(withTitle: "Cancel")
            confirm.addButton(withTitle: "Discard")
            if confirm.runModal() == .alertSecondButtonReturn { composer.recover(post, discard: true) }
        default: break
        }
    }

    private func review(_ note: PendingNote) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = services.outcomes[note.id] ?? "Delivery unconfirmed"
        let eligible = note.canResend(as: services.account.publicKey, relays: services.relays)
            && services.outcomes[note.id] != "Accepted"
        let explanation = eligible
            ? "A relay may already have this note. Resend uses the same signed event."
            : "Resend requires the original account, valid event and all original relays."
        alert.informativeText = explanation
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: 185))
        scroll.hasVerticalScroller = true
        let view = NSTextView(frame: scroll.bounds)
        view.isEditable = false
        view.isVerticallyResizable = true
        view.textContainer?.widthTracksTextView = true
        view.font = .systemFont(ofSize: 13)
        view.string = note.event.content + "\n\n" + note.author + "\n" +
            note.destinations.map(\.absoluteString).joined(separator: "\n")
        scroll.documentView = view
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Resend").isEnabled = eligible
        alert.addButton(withTitle: "Copy Text")
        alert.addButton(withTitle: "Discard…")
        switch alert.runModal() {
        case .alertSecondButtonReturn: services.resend(note)
        case .alertThirdButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(note.event.content, forType: .string)
        case NSApplication.ModalResponse(rawValue: 1003):
            let confirm = NSAlert()
            confirm.messageText = "Remove this local recovery copy?"
            confirm.informativeText = "This does not delete a note from relays."
            confirm.addButton(withTitle: "Cancel")
            confirm.addButton(withTitle: "Discard")
            if confirm.runModal() == .alertSecondButtonReturn { services.discard(note) }
        default: break
        }
    }
}
