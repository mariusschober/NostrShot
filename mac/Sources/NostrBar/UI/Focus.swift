import AppKit

/// The writing pane works without activating the app. Settings, dialogs and
/// the file browser can't, so they borrow the focus and hand it back.
@MainActor
enum Focus {
    private static var lender: NSRunningApplication?

    static func borrow() {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() { lender = front }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Returns to the app the person came from once no window of ours needs the
    /// keyboard. Someone who has moved on to another app is left alone.
    static func giveBack() {
        guard let app = lender, NSApp.keyWindow == nil,
              !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
        lender = nil
        guard !app.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else { return }
        NSApp.yieldActivation(to: app)
        app.activate()
    }

    /// For `windowWillClose`, when the window is still on screen.
    static func giveBackSoon() { DispatchQueue.main.async { giveBack() } }
}
