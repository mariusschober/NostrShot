import AppKit
import SwiftUI
import Testing

@testable import NostrBar

/// Keeps a question instead of showing it, so that nothing comes on screen.
private final class QuietWindow: NSWindow {
    private(set) var question: NSWindow?
    private var completion: ((NSApplication.ModalResponse) -> Void)?

    override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        question = sheet
        completion = handler
    }

    func answer(_ button: NSApplication.ModalResponse) {
        question = nil
        completion?(button)
    }
}

/// Uses the real page in a window that is never shown.
@MainActor
struct SettingsTests {
    private let keychain: MemoryKeychain
    private let lock = TestLock()
    private let services: AppServices

    init() {
        _ = NSApplication.shared
        keychain = MemoryKeychain([AppConstants.keychainAccount: Data(repeating: 7, count: 32)])
        services = AppServices(preferences: Preferences(defaults: PassingDefaults()),
                               keyManager: KeyManager(keychain: keychain, lock: lock),
                               relayPool: RelayPool(resting: true, makeTransport: SimulatedRelay.make), file: nil)
    }

    /// As after an update from 1.3.1, unless the key is sealed first.
    private func page(sealed: Bool = false) async throws -> QuietWindow {
        await services.reloadAccount()
        if sealed {
            try await services.keyManager.sealStoredKey()
            await services.refreshProtection()
        }
        let window = QuietWindow(contentViewController: NSHostingController(rootView: YouSettings(services: services)))
        window.isReleasedWhenClosed = false
        window.layoutIfNeeded()
        return window
    }

    /// “Ask before every post” is the only switch on the page.
    private func askSwitch(in window: NSWindow) throws -> NSSwitch {
        func switches(_ view: NSView) -> [NSSwitch] { (view as? NSSwitch).map { [$0] } ?? view.subviews.flatMap(switches) }
        let found = switches(try #require(window.contentView))
        #expect(found.count == 1)
        return try #require(found.first)
    }

    private func wait(until done: () throws -> Bool) async rethrows {
        for _ in 0..<200 where try !done() { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(50))
    }

    @Test func theSwitchOffersToSealTheKeyFirst() async throws {
        let window = try await page()
        #expect(services.protection == .keychain)
        #expect(try askSwitch(in: window).isEnabled)

        try askSwitch(in: window).performClick(nil)
        await wait { window.question != nil }
        window.answer(.alertThirdButtonReturn) // Cancel
        try await Task.sleep(for: .milliseconds(100))
        #expect(services.protection == .keychain)
        #expect(lock.questions.isEmpty)
        #expect(try askSwitch(in: window).state == .off)

        try askSwitch(in: window).performClick(nil)
        await wait { window.question != nil }
        window.answer(.alertFirstButtonReturn) // I have a backup
        await wait { services.protection == .enclaveAndPerson }
        #expect(services.protection == .enclaveAndPerson)
        #expect(lock.questions.count == 1)
        #expect(Set(keychain.items.keys) == [AppConstants.sealedKeyAccount])
        #expect(try askSwitch(in: window).state == .on)
    }

    @Test func theSwitchShowsWhatIsTrueAndThePageStaysStill() async throws {
        let window = try await page(sealed: true)
        var heights = Set<CGFloat>()
        let watch = Task {
            while !Task.isCancelled {
                if let height = window.contentView?.fittingSize.height { heights.insert(height) }
                try? await Task.sleep(for: .microseconds(200))
            }
        }
        lock.set(declines: true)
        try askSwitch(in: window).performClick(nil)
        await wait { lock.questions.count == 1 }
        // The page takes no clicks while a change is under way.
        try await wait { try askSwitch(in: window).isEnabled }
        #expect(services.protection == .enclave)
        #expect(try askSwitch(in: window).state == .off)

        lock.set()
        try askSwitch(in: window).performClick(nil)
        await wait { services.protection == .enclaveAndPerson }
        #expect(services.protection == .enclaveAndPerson)
        #expect(try askSwitch(in: window).state == .on)
        watch.cancel()
        #expect(heights.count == 1)
    }

    @Test func aMacWithoutASecureEnclaveCannotAsk() async throws {
        lock.set(available: false)
        #expect(try !askSwitch(in: try await page()).isEnabled)
    }
}
