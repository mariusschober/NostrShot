import AppKit
import KeyboardShortcuts

private func stop(_ reason: String, line: Int = #line) -> Never {
    print("Failed: \(reason) (line \(line))")
    exit(EXIT_FAILURE)
}

/// Checks for the packaged app. They run only in the test build or with
/// --smoke-settings, never read the owner's key and never contact a relay.
extension AppDelegate {
    /// Waits in the menu bar after one use, as on an ordinary day, to be measured from outside.
    func rest() async {
        menuBar.install()
        services.account = .ready(npub: "sample", hex: "")
        newPostRequested()
        try? await Task.sleep(for: .seconds(1))
        composer.hide()
        print("Resting")
    }

    func runChecks() async {
        func recorderCount(_ view: NSView) -> Int {
            if view is KeyboardShortcuts.RecorderCocoa { return 1 }
            return view.subviews.reduce(0) { $0 + recorderCount($1) }
        }
        let front = NSWorkspace.shared.frontmostApplication
        // `NSApp.isActive` is no help here: AppKit also sets it while a pane like this has the keyboard.
        func frontIsUnchanged() -> Bool {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == front?.processIdentifier
        }
        // A test instance must never read the owner's Keychain or publish.
        services.account = .missing
        settingsWindow.window.ignoresMouseEvents = true
        let menu = NSMenu()
        menuBar.menuWillOpen(menu)
        guard menu.item(withTitle: "Copy Last Note Link")?.isEnabled == false,
              let settings = menu.item(withTitle: "Settings…"), let action = settings.action else { stop("The menu is incomplete") }
        menuBar.onSettings = { [weak self] in self?.openSettings() }
        // Start as in real life: this app has never been active, and another one is in front.
        guard frontIsUnchanged(), front?.processIdentifier != getpid() else { stop("Start this check in the background: open -g") }
        guard !composer.isVisible, composer.editor != nil, composer.editor?.window?.isKeyWindow == false
            else { stop("Hidden editor preparation failed") }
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
                  let content = editor.window?.contentView else { stop("The composer did not get the keyboard") }
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            guard frontIsUnchanged() else {
                stop("The composer took over from the app in front")
            }
            if attempt == 5 {
                try? await Task.sleep(for: .milliseconds(160))
                guard composer.isVisible else { stop("The composer closed by itself") }
                snapshot(content, name: "Composer")
                await checkEditing(editor)
                await checkImages()
            }
            composer.hide()
        }
        newPostRequested()
        guard let editor = composer.editor else { stop("No editor") }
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
        guard composer.text == String(repeating: "a", count: 64) else { stop("Typing lost letters") }
        latencies.sort()
        print("Insertion + synchronous layout ms, median and p95", latencies[32], latencies[60])
        composer.hide()
        // The image picker made this app active. Closing the pane returns the focus.
        for _ in 0..<100 where !frontIsUnchanged() { try? await Task.sleep(for: .milliseconds(10)) }
        guard frontIsUnchanged(), NSApp.keyWindow == nil else { stop("The keyboard did not go back. In front: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing")") }
        print("Passed: the app in front stays active while you write and has the keyboard back afterwards")
        print("Action to editable (ms), first then warm: \(times)")

        for run in 1...2 {
            guard NSApp.sendAction(action, to: settings.target, from: settings) else { stop("Settings did not open") }
            try? await Task.sleep(for: .milliseconds(500))
            let window = settingsWindow.window
            settingsWindow.show(.general)
            try? await Task.sleep(for: .milliseconds(200))
            guard window.isVisible, let content = window.contentView,
                  recorderCount(content) == 3 else { stop("Settings lack a shortcut recorder") }
            if run == 1 { snapshot(content, name: "Settings") }
            window.close()
        }
        print("Passed: Settings opened twice with three shortcut recorders")

        // Settings made this app active. Closing it returns the focus, and writing works as before.
        try? await Task.sleep(for: .milliseconds(700))
        guard frontIsUnchanged() else { stop("The focus did not go back after Settings") }
        newPostRequested()
        try? await Task.sleep(for: .milliseconds(900))
        guard composer.isVisible, composer.panel.isKeyWindow, frontIsUnchanged()
            else { stop("The composer did not stay open after Settings") }
        composer.hide()
        print("Passed: the composer opens and stays after Settings was open")
        NSApp.terminate(nil)
    }

    private func checkEditing(_ editor: ComposerTextView) async {
        func key(_ letter: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) {
            guard let window = editor.window, window.isKeyWindow,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: letter, charactersIgnoringModifiers: letter,
                    isARepeat: false, keyCode: code) else { stop("The composer lost the keyboard before “\(letter)”") }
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
                stop("\(label), lengths \(editor.string.utf16.count)/\(composer.text.utf16.count), selection \(editor.selectedRange()), undo \(editor.undoManager?.canUndo == true), redo \(editor.undoManager?.canRedo == true)")
            }
            print("Passed: \(label)")
        }
        let all = NSRange(location: 0, length: sample.utf16.count)
        require(editor.selectedRange() == all, "Select All across lines and emoji")
        for letter in ["x", "c", "v"] {
            let item = NSApp.mainMenu?.item(withTitle: "Edit")?.submenu?.items.first { $0.keyEquivalent == letter }
            guard let action = item?.action else { stop("Unexpected state") }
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
        newPostRequested()
        try? await Task.sleep(for: .milliseconds(50))
        key("w", 13)
        try? await Task.sleep(for: .milliseconds(50))
        require(!composer.isVisible && composer.text == "Small again\n", "⌘W closes and keeps the draft")
    }

    /// Exercise the actual composer using an isolated pasteboard and generated
    /// pixels. Smoke mode has no author, never requests upload or signs a note.
    private func checkImages() async {
        newPostRequested()
        guard let editor = composer.editor, let window = editor.window else { stop("Unexpected state") }
        if CommandLine.arguments.contains("--check-picker") {
            try? await Task.sleep(for: .milliseconds(100))
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "o", charactersIgnoringModifiers: "o",
                    isARepeat: false, keyCode: 31) else { stop("Unexpected state") }
            NSApp.sendEvent(event)
            let end = ContinuousClock.now + .seconds(4)
            while window.attachedSheet == nil && ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard let picker = window.attachedSheet as? NSOpenPanel, picker.allowsMultipleSelection,
                  composer.isVisible else { stop("Picker did not open") }
            picker.cancel(nil)
            try? await Task.sleep(for: .milliseconds(500))
            guard composer.isVisible, window.attachedSheet == nil else { stop("Unexpected state") }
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
                  editor.receiveImages(from: board) else { stop("Unexpected state") }
        }
        let deadline = ContinuousClock.now + .seconds(4)
        while composer.preparing && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        try? await Task.sleep(for: .milliseconds(180))
        guard composer.images.count == 2, window.frame.height > AppConstants.composerSize.height + 60,
              let content = window.contentView else { stop("Image preview failed") }
        snapshot(content, name: "Images")
        for item in composer.images { composer.removeImage(item) }
        try? await Task.sleep(for: .milliseconds(120))
        guard composer.images.isEmpty, window.frame.height == AppConstants.composerSize.height,
              services.imagePosts.isEmpty else { stop("Unexpected state") }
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
}
