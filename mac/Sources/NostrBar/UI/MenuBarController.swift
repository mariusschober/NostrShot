import AppKit
import ServiceManagement
import KeyboardShortcuts

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Installs and manages the menu bar (status) item.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var needsAttention = false
    private var glowing: Task<Void, Never>?
    private let services: AppServices
    init(services: AppServices) { self.services = services }

    var onNewPost: (() -> Void)?
    var onCaptureSelection: (() -> Void)?
    var onDictate: (() -> Void)?
    var onCopyLastNoteLink: (() -> Void)?
    var onSettings: (() -> Void)?

    var onReviewUpload: ((ImagePost) -> Void)?
    var onReview: ((PendingNote) -> Void)?

    func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.iconNormal

        // Left click opens a new post; right click (or control-click) opens the
        // menu. The menu is popped up programmatically on demand.
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        self.menu = menu
        let button = item.button!
        button.action = #selector(statusItemClicked)
        button.target = self
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
    }

    private var menu: NSMenu?

    @objc private func statusItemClicked() {
        guard let event = NSApp.currentEvent else {
            onNewPost?()
            return
        }
        if event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showMenu()
        } else {
            onNewPost?()
        }
    }

    private func showMenu() {
        guard let item = statusItem, let button = item.button, let menu else { return }
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

    /// Changes only when something needs you. A relay that rests is not a problem.
    func refreshIcon() {
        needsAttention = services.hasUnsent || services.recoveryError != nil || services.relays.isEmpty ||
            (services.account != .loading && services.account.publicKey == nil)
        if glowing == nil { statusItem?.button?.image = needsAttention ? Self.iconAttention : Self.iconNormal }
        statusItem?.button?.toolTip = services.hasUnsent ? "Something wasn’t sent" : AppConstants.productName
    }

    /// The lights have landed: the icon shines for a moment.
    func glow() {
        glowing?.cancel()
        statusItem?.button?.image = Self.iconGlowing
        glowing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self else { return }
            glowing = nil
            refreshIcon()
        }
    }

    /// The middle of the icon and its screen, or nil when macOS hides the icon.
    var place: (point: CGPoint, screen: NSScreen)? {
        guard let window = statusItem?.button?.window, window.isVisible, let screen = window.screen,
              screen.frame.contains(window.frame), window.frame.minY >= screen.visibleFrame.maxY - 2 else { return nil }
        return (CGPoint(x: window.frame.midX, y: window.frame.midY), screen)
    }

    private static let iconNormal = icon(description: AppConstants.productName) { context, rect in
        context.addPath(ShotMark.outline(in: rect, flipped: false))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fillPath()
    }

    private static let iconGlowing: NSImage = {
        let image = icon(description: AppConstants.productName) { context, rect in
            let cut = ShotMark.small, place = ShotMark.fit(cut, into: rect, flipped: false)
            for (light, path) in zip(cut.lights, cut.paths) {
                LightImage.fill(path.moved(by: place), light: light, place: place, in: context, tone: .spectrum, dark: false)
            }
            context.addPath(cut.dot.moved(by: place))
            context.setFillColor(ShotMark.color(0x8E5BFF))
            context.fillPath()
        }
        image.isTemplate = false
        return image
    }()

    private static func icon(description: String, _ draw: @escaping (CGContext, CGRect) -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(context, rect)
            return true
        }
        image.accessibilityDescription = description
        image.isTemplate = true
        return image
    }

    private static let iconAttention: NSImage? = {
        let image = NSImage(systemSymbolName: "exclamationmark.circle.fill",
                            accessibilityDescription: AppConstants.productName + ", needs attention")
        image?.isTemplate = true
        return image
    }()

    /// Rebuilt each time the menu opens so shortcuts and state stay current.
    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        let newPost = NSMenuItem(title: "New Post", action: #selector(newPostClicked), keyEquivalent: "")
        newPost.target = self
        if let shortcut = KeyboardShortcuts.getShortcut(for: .newPost) {
            newPost.setShortcut(shortcut)
        }
        newPost.image = Self.iconNormal
        menu.addItem(newPost)

        let capture = NSMenuItem(title: "Capture Selection", action: #selector(captureClicked), keyEquivalent: "")
        capture.target = self
        if let shortcut = KeyboardShortcuts.getShortcut(for: .captureSelection) {
            capture.setShortcut(shortcut)
        }
        capture.image = NSImage(systemSymbolName: "text.cursor", accessibilityDescription: nil)
        menu.addItem(capture)

        let dictate = NSMenuItem(title: "Dictate", action: #selector(dictateClicked), keyEquivalent: "")
        dictate.target = self
        if let shortcut = KeyboardShortcuts.getShortcut(for: .startDictation) {
            dictate.setShortcut(shortcut)
        }
        dictate.image = NSImage(systemSymbolName: "mic", accessibilityDescription: nil)
        menu.addItem(dictate)

        menu.addItem(.separator())
        if let message = services.recoveryError { menu.addItem(.sectionHeader(title: message)) }
        if !services.uploading.isEmpty {
            menu.addItem(.sectionHeader(title: "Uploading images · \(services.uploading.count)"))
        }
        for post in services.imagePosts.reversed() where !services.uploading.contains(post.id) {
            let time = post.created.formatted(date: .omitted, time: .standard)
            let item = NSMenuItem(title: "Unsent image post · \(time)…", action: #selector(reviewUpload(_:)), keyEquivalent: "")
            item.representedObject = post.id.uuidString
            item.target = self
            menu.addItem(item)
        }
        if !services.sending.isEmpty {
            menu.addItem(.sectionHeader(title: "Sending · \(services.sending.count)"))
        }
        let waiting = services.unconfirmed.filter { !services.sending.contains($0.id) }
        for note in waiting.reversed() {
            let state = services.outcomes[note.id] ?? "Unconfirmed"
            let time = Date(timeIntervalSince1970: TimeInterval(note.event.createdAt))
                .formatted(date: .abbreviated, time: .standard)
            let item = NSMenuItem(title: "\(state) · \(time)…", action: #selector(review(_:)), keyEquivalent: "")
            item.representedObject = note.id
            item.target = self
            menu.addItem(item)
        }
        if let receipt = services.receipt { menu.addItem(.sectionHeader(title: receipt)) }
        let copyLink = NSMenuItem(title: "Copy Last Note Link", action: #selector(copyLinkClicked), keyEquivalent: "")
        copyLink.target = self
        copyLink.isEnabled = services.lastPublishedEvent != nil
        menu.addItem(copyLink)

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Settings…", action: #selector(settingsClicked), keyEquivalent: ",")
        settings.target = self
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settings)

        let quit = NSMenuItem(
            title: "Quit \(AppConstants.productName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.addItem(quit)
    }

    @objc private func reviewUpload(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let post = services.imagePosts.first(where: { $0.id.uuidString == id }) else { return }
        onReviewUpload?(post)
    }

    @objc private func review(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let note = services.unconfirmed.first(where: { $0.id == id }) else { return }
        onReview?(note)
    }

    @objc private func newPostClicked() { onNewPost?() }
    @objc private func captureClicked() { onCaptureSelection?() }
    @objc private func dictateClicked() { onDictate?() }
    @objc private func copyLinkClicked() { onCopyLastNoteLink?() }
    @objc private func settingsClicked() { onSettings?() }
}
