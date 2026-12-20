import AppKit
import SwiftUI

/// Small utility-style windows hosting SwiftUI content.
@MainActor
final class SettingsWindowController {
    let window: NSWindow

    init(services: AppServices) {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 530, height: 610),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "\(AppConstants.productName) Settings"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: SettingsView(services: services))
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class SetupWindowController {
    let window: NSWindow

    init(services: AppServices, mode: SetupView.Mode, onDone: @escaping () -> Void) {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 450, height: 280),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to \(AppConstants.productName)"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: SetupView(mode: mode, services: services, onDone: onDone))
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window.orderOut(nil)
    }
}
