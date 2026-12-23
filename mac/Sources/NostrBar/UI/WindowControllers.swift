import AppKit
import SwiftUI

/// The native settings window: one toolbar tab for each question you may have.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let tabs = SettingsTabs()
    private let services: AppServices

    init(services: AppServices) {
        self.services = services
        tabs.tabStyle = .toolbar
        for tab in SettingsTab.allCases {
            let page: NSViewController = switch tab {
            case .you: Self.page(YouSettings(services: services))
            case .relays: Self.page(RelaySettings(services: services))
            case .general: Self.page(GeneralSettings(services: services))
            }
            page.title = tab.title
            let item = NSTabViewItem(viewController: page)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        window = NSWindow(contentViewController: tabs)
        super.init()
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        tabs.onSelect = { [weak self] in self?.updateRelays() }
    }

    private static func page(_ view: some View) -> NSViewController {
        let page = NSHostingController(rootView: view)
        page.sizingOptions = [.preferredContentSize]
        return page
    }

    func select(_ tab: SettingsTab) { tabs.selectedTabViewItemIndex = tab.rawValue }

    func show(_ tab: SettingsTab? = nil) {
        if let tab { select(tab) }
        Focus.borrow()
        window.makeKeyAndOrderFront(nil)
        updateRelays()
    }

    /// Relays connect only while their lights are on screen.
    func updateRelays(closing: Bool = false) {
        services.useRelays(for: .settings, !closing && window.isVisible
                           && tabs.selectedTabViewItemIndex == SettingsTab.relays.rawValue)
    }

    func windowWillClose(_ notification: Notification) {
        updateRelays(closing: true)
        Focus.giveBackSoon()
    }
}

private final class SettingsTabs: NSTabViewController {
    var onSelect: (() -> Void)?

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        onSelect?()
    }
}

@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let onClose: () -> Void

    init(services: AppServices, step: SetupView.Step = .welcome, onClose: @escaping () -> Void) {
        self.onClose = onClose
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 500),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = "Welcome to \(AppConstants.productName)"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self
        window.center()
        let hosting = NSHostingView(rootView: SetupView(mode: .initial, services: services, step: step) { [weak self] in
            self?.window.close()
        })
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        window.contentView = hosting
    }

    func show() {
        Focus.borrow()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
        Focus.giveBackSoon()
    }
}
