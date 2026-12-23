import AppKit
import KeyboardShortcuts

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let smoke = NostrBarApp.smoke
    lazy var services: AppServices = {
        smoke ? Simulation.services() : AppServices()
    }()

    lazy var composer = ComposerController(services: services)
    lazy var menuBar = MenuBarController(services: services)
    lazy var settingsWindow = SettingsWindowController(services: services)
    private var setupWindow: SetupWindowController?
    let shot = Shot()
    lazy var receipt = Receipt(services: services)

    func applicationDidFinishLaunching(_ notification: Notification) {
        EditingMenu.install(settings: #selector(settingsRequested), target: self)
        DispatchQueue.main.async { [weak self] in self?.composer.prepareEditor() }
        // Exercise the packaged UI without loading an identity or connecting to relays.
        if smoke {
            if NostrBarApp.isolatedCheck {
                let output = Bundle.main.bundleURL.deletingLastPathComponent()
                setenv("NOSTRBAR_SMOKE_OUTPUT", output.path, 1)
                freopen(output.appendingPathComponent("check.log").path, "w", stdout)
                setbuf(stdout, nil)
            }
            Task {
                #if DEBUG
                if CommandLine.arguments.contains("--gallery") { await showGallery() }
                #endif
                if CommandLine.arguments.contains("--rest") { await rest() } else { await runChecks() }
            }
            return
        }
        menuBar.install()
        menuBar.onReviewUpload = { [weak self] in self?.reviewUpload($0) }
        menuBar.onReview = { [weak self] in self?.review($0) }
        services.openSettings = { [weak self] in self?.openSettings($0) }
        services.onFlight = { [weak self] in self?.launch($0) }
        receipt.onReview = { [weak self] in self?.review($0) }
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

        composer.onNeedsSetup = { [weak self] in self?.showSetup() }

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

        // Development hook: NOSTRBAR_DEBUG_COMPOSER=1 opens the composer at launch.
        if ProcessInfo.processInfo.environment["NOSTRBAR_DEBUG_COMPOSER"] == "1" {
            composer.showOrFocus()
        }

        // Identity loads in the background; UI must never wait on Keychain.
        Task {
            await services.reloadAccount()
            menuBar.refreshIcon()
            if services.account == .missing { showSetup() }
            else if services.account.publicKey == nil { openSettings(.you) }
        }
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
        guard let event = services.lastPublishedEvent, let link = Nip19.webLink(to: event) else { return }
        Clipboard.copy(link)
    }

    @objc private func settingsRequested() { openSettings() }

    func openSettings(_ tab: SettingsTab? = nil) {
        if let setupWindow { setupWindow.show(); return }
        // The menu bar's exclamation mark leads to what is missing.
        settingsWindow.show(tab ?? (services.account.publicKey == nil ? .you : services.relays.isEmpty ? .relays : nil))
    }

    private func showSetup() {
        if setupWindow == nil {
            setupWindow = SetupWindowController(services: services) { [weak self] in
                self?.setupWindow = nil
                self?.menuBar.refreshIcon()
            }
        }
        setupWindow?.show()
    }

    /// Fires the lights from the composer into the menu bar, then shows the receipt.
    func launch(_ flight: Flight) {
        let start = composer.takeLaunch()
        let screen = start.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } }
            ?? menuBar.place?.screen ?? NSScreen.main
        guard let screen else { return }
        // Stay on the screen of the composer. Its own menu bar may not show the icon.
        let icon = menuBar.place.flatMap { $0.screen == screen ? $0.point : nil }
        let target = icon ?? CGPoint(x: screen.visibleFrame.maxX - 80, y: screen.visibleFrame.maxY + 8)
        let land: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            menuBar.glow()
            receipt.show(flight, below: target, on: screen)
        }
        guard let start, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { land(); return }
        shot.fire(lights: flight.relays.count, from: start, to: target, on: screen, landed: land)
    }

    private func review(_ flight: Flight) {
        if let id = flight.note?.id, let note = services.unconfirmed.first(where: { $0.id == id }) { review(note) }
        else if let post = services.imagePosts.last(where: { !services.uploading.contains($0.id) }) { reviewUpload(post) }
    }

    private func reviewUpload(_ post: ImagePost) {
        Focus.borrow()
        defer { Focus.giveBack() }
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
        Focus.borrow()
        defer { Focus.giveBack() }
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
