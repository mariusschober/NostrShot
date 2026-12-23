import AppKit
import os
import SwiftUI

/// Everything the packaged checks need instead of the owner's key, notes and relays.
enum Simulation {
    @MainActor
    static func services(keychain: PassingKeychain = PassingKeychain()) -> AppServices {
        var preferences = Preferences(defaults: PassingDefaults())
        preferences.playSound = false
        return AppServices(preferences: preferences, keyManager: KeyManager(keychain: keychain),
                           relayPool: RelayPool(resting: true, makeTransport: SimulatedRelay.make), file: nil)
    }
}

/// Preferences that last as long as the process. They never reach the disk.
final class PassingDefaults: UserDefaults, @unchecked Sendable {
    private let values = OSAllocatedUnfairLock(uncheckedState: [String: Any]())

    init() { super.init(suiteName: nil)! }

    override func object(forKey name: String) -> Any? { values.withLockUnchecked { $0[name] } }
    override func set(_ value: Any?, forKey name: String) { values.withLockUnchecked { $0[name] = value } }
    override func removeObject(forKey name: String) { values.withLockUnchecked { $0[name] = nil } }
}

/// A Keychain that lasts as long as the process.
final class PassingKeychain: IdentityStore {
    private let items = OSAllocatedUnfairLock(initialState: [String: Data]())
    func get(_ account: String) throws -> Data? { items.withLock { $0[account] } }
    func set(_ data: Data, account: String) throws { items.withLock { $0[account] = data } }
    func remove(_ account: String) { items.withLock { $0[account] = nil } }
}

/// A relay inside this process. The last standard relay refuses every note.
final class SimulatedRelay: RelayTransport {
    private let open: @Sendable () -> Void
    private let delay: Duration
    private let refuses: Bool
    private let answers = AsyncStream<Data>.makeStream()

    static let make: RelayTransportFactory = { url, open, _ in SimulatedRelay(url: url, open: open) }

    private init(url: URL, open: @escaping @Sendable () -> Void) {
        self.open = open
        delay = .milliseconds(90 + (url.host()?.count ?? 0) * 9)
        refuses = url.absoluteString == AppConstants.defaultRelays.last
    }

    func start() { Task { try? await Task.sleep(for: delay); open() } }
    func cancel() { answers.continuation.finish() }
    func ping(completion: @escaping @Sendable (Bool) -> Void) { completion(true) }

    func send(_ message: String) async throws {
        let fields = try JSONSerialization.jsonObject(with: Data(message.utf8)) as? [Any]
        guard let event = fields?.last as? [String: Any], let id = event["id"] as? String else { throw CancellationError() }
        try await Task.sleep(for: delay)
        let answer: [Any] = ["OK", id, !refuses, refuses ? "blocked: simulated" : ""]
        answers.continuation.yield(try JSONSerialization.data(withJSONObject: answer))
    }

    func receive() async throws -> Data {
        for await data in answers.stream { return data }
        throw CancellationError()
    }
}

#if DEBUG
/// Shows every surface over a sample desktop and photographs it, for review.
/// `scripts/gallery.sh` builds and starts it.
///
/// Everything happens directly above the desktop, behind a window that is open anyway. You see
/// nothing of it, and it needs neither the pointer nor the keyboard. Release builds do not contain it.
@MainActor
private enum Studio {
    private static let floor = Int(CGWindowLevelForKey(.desktopIconWindow))
    static func level(_ step: Int) -> NSWindow.Level { NSWindow.Level(rawValue: floor + step) }

    /// The windows of other apps, in the coordinates of the window list.
    static func covers() -> [CGRect] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        return (windows ?? []).compactMap { window -> CGRect? in
            guard window[kCGWindowLayer as String] as? Int == 0, window[kCGWindowAlpha as String] as? Double == 1,
                  window[kCGWindowOwnerPID as String] as? Int32 != getpid(),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
    }

    /// The largest place behind another window, on the sharpest screen that has one.
    static func hidingPlace() -> (screen: NSScreen, area: NSRect, cover: CGRect)? {
        guard let main = NSScreen.screens.first else { return nil }
        var best: (screen: NSScreen, area: NSRect, cover: CGRect)?
        for screen in NSScreen.screens {
            for cover in covers() {
                let area = NSRect(x: cover.minX, y: main.frame.maxY - cover.maxY, width: cover.width, height: cover.height)
                    .intersection(screen.visibleFrame)
                guard area.width >= 1100, area.height >= 700 else { continue }
                func worth(_ screen: NSScreen, _ area: NSRect) -> (CGFloat, CGFloat) {
                    (screen.backingScaleFactor, area.width * area.height)
                }
                if let old = best, worth(old.screen, old.area) >= worth(screen, area) { continue }
                best = (screen, area, cover)
            }
        }
        return best
    }

    private typealias Shutter = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let shutter = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")
        .map { unsafeBitCast($0, to: Shutter.self) }

    /// What lies below a window, as if nothing above it was open.
    static func picture(of area: NSRect, below lens: NSWindow) -> CGImage? {
        guard let main = NSScreen.screens.first else { return nil }
        let flipped = CGRect(x: area.minX, y: main.frame.maxY - area.maxY, width: area.width, height: area.height)
        let below: CGWindowListOption = [.optionOnScreenBelowWindow]
        return shutter?(flipped, below.rawValue, CGWindowID(lens.windowNumber), 1 << 3)?.takeRetainedValue()
    }

    static func save(_ image: CGImage?, _ name: String) {
        guard let image else { print("No picture of", name); return }
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NOSTRBAR_GALLERY"] ?? NSTemporaryDirectory())
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: folder.appending(path: name + ".png"))
    }
}

extension AppDelegate {
    func showGallery() async {
        setbuf(stdout, nil)
        guard let (screen, area, cover) = Studio.hidingPlace() else { print("No window is large enough to hide behind"); exit(9) }
        let watch = Task {
            while !Task.isCancelled {
                if !Studio.covers().contains(where: { $0.contains(cover) }) { print("Stopped: the window in front moved"); exit(3) }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        defer { watch.cancel() }

        func window(_ level: Int, _ frame: NSRect) -> NSWindow {
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = Studio.level(level)
            window.ignoresMouseEvents = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            return window
        }
        let stage = window(1, area), lens = window(9, NSRect(x: area.minX, y: area.minY, width: 1, height: 1))
        composer.panel.level = Studio.level(2)
        Receipt.level = Studio.level(3)
        Shot.level = Studio.level(4)
        stage.contentView = NSHostingView(rootView: SampleDesktop())
        stage.orderFrontRegardless()
        lens.orderFrontRegardless()

        let key = Data((0..<32).map { _ in UInt8.random(in: 1...250) })
        _ = try? await services.keyManager.importKey(key.map { String(format: "%02x", $0) }.joined())
        await services.reloadAccount()
        services.openSettings = { _ in }

        let wanted = Set(CommandLine.arguments.drop { $0 != "--gallery" }.dropFirst())
        func centred(_ window: NSWindow) {
            window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        }
        func wants(_ name: String) -> Bool { wanted.isEmpty || wanted.contains(name) }
        for (mode, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)]
        where wanted.isDisjoint(with: ["light", "dark"]) || wanted.contains(mode) {
            NSApp.appearance = NSAppearance(named: name)
            stage.contentView = NSHostingView(rootView: SampleDesktop())
            await pause(600)
            if wants("composer") { await composerGallery(mode, lens, on: screen) }
            if wants("receipt") { await receiptGallery(mode, lens, on: screen) }
            if wants("settings") {
                await settingsGallery(mode, lens, place: centred)
                await updatedGallery(mode, lens, place: centred)
            }
            if wants("shot") { await shotGallery(mode, lens, area, on: screen) }
            if wants("guide") { await guideGallery(mode, lens, on: screen) }
        }
        NSApp.appearance = nil
        if wants("welcome") { await welcomeGallery(lens, place: centred) }
        print("Gallery finished")
        exit(EXIT_SUCCESS)
    }

    private func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    /// Photographs a window with a little of what surrounds it.
    private func photograph(_ window: NSWindow, _ lens: NSWindow, _ name: String) {
        Studio.save(Studio.picture(of: window.frame.insetBy(dx: -40, dy: -40), below: lens), name)
    }

    private func composerGallery(_ mode: String, _ lens: NSWindow, on screen: NSScreen) async {
        composer.prepareEditor()
        services.useRelays(for: .composer, true)
        let panel = composer.panel
        panel.place(on: screen)
        panel.orderFrontRegardless()
        await pause(700)
        photograph(panel, lens, "composer-\(mode)-1-empty")
        composer.text = "Freedom is being able to publish without asking anyone."
        await pause(500)
        photograph(panel, lens, "composer-\(mode)-2-text")
        composer.text = "Your words belong to you.\n\nEach relay keeps its own copy, so nobody can switch you off. Write it down, press ⌘↩, and it is out in the world before the thought is gone.\n\nThat is all there is to it."
        await pause(400)
        photograph(panel, lens, "composer-\(mode)-3-long")
        composer.text = "A sunrise for everyone 🌅"
        composer.attach([NSColor.systemOrange, .systemTeal, .systemPink].compactMap { color in
            let picture = NSImage(size: NSSize(width: 240, height: 180), flipped: false) { rect in
                NSGradient(colors: [color, .white])?.draw(in: rect, angle: 70)
                return true
            }
            return picture.tiffRepresentation.map(ImageInput.data)
        })
        await pause(900)
        photograph(panel, lens, "composer-\(mode)-4-images")
        for image in composer.images { composer.removeImage(image) }
        composer.text = "Oops " + "nsec1" + String(repeating: "q", count: 58)
        composer.flushDraftSave()
        await pause(400)
        photograph(panel, lens, "composer-\(mode)-5-key")
        composer.removeKeyFromText()
        composer.text = ""
        await pause(200)
        composer.hide()
    }

    /// The pictures of the composer in the guides, with some of the landscape around it.
    private func guideGallery(_ mode: String, _ lens: NSWindow, on screen: NSScreen) async {
        composer.prepareEditor()
        services.useRelays(for: .composer, true)
        composer.text = "Good ideas often start as a question."
        composer.panel.place(on: screen)
        composer.panel.orderFrontRegardless()
        await pause(900)
        let panel = composer.panel.frame
        let view = NSRect(x: panel.midX - 440, y: panel.minY - 230, width: 880, height: panel.height + 290)
        Studio.save(Studio.picture(of: view, below: lens), "guide-\(mode)")
        if let folder = ProcessInfo.processInfo.environment["NOSTRBAR_BACKDROP"] {
            composer.text = "Two views of the same lake."
            composer.attach(["light", "dark"].map { .file(URL(fileURLWithPath: "\(folder)/\($0).jpg")) })
            await pause(1600)
            photograph(composer.panel, lens, "guide-\(mode)-photos")
            for image in composer.images { composer.removeImage(image) }
        }
        composer.text = ""
        composer.hide()
        await pause(250)
    }

    private func receiptGallery(_ mode: String, _ lens: NSWindow, on screen: NSScreen) async {
        let relays = services.relays
        let anchor = CGPoint(x: screen.visibleFrame.maxX - 320, y: screen.visibleFrame.maxY + 8)
        let area = Receipt.frame(below: anchor, on: screen).insetBy(dx: -40, dy: -30)
        func photograph(_ name: String) { Studio.save(Studio.picture(of: area, below: lens), "receipt-\(mode)-" + name) }
        let flight = Flight(relays: relays, uploading: 2)
        receipt.show(flight, below: anchor, on: screen)
        await pause(400)
        photograph("1-uploading")
        flight.stage = .posted
        for relay in relays.dropLast() { flight.answer(from: relay, .accepted("")) }
        await pause(400)
        photograph("2-posted")
        let failed = Flight(relays: relays)
        failed.stage = .failed("You’re offline")
        receipt.show(failed, below: anchor, on: screen)
        await pause(400)
        photograph("3-failed")
        receipt.close()
        await pause(250)
    }

    private func settingsGallery(_ mode: String, _ lens: NSWindow, place: (NSWindow) -> Void) async {
        let window = settingsWindow.window
        window.level = Studio.level(2)
        for tab in SettingsTab.allCases {
            settingsWindow.select(tab)
            window.orderFrontRegardless()
            settingsWindow.updateRelays()
            await pause(500)
            place(window)
            await pause(500)
            photograph(window, lens, "settings-\(mode)-\(tab)")
        }
        window.close()
    }

    /// Settings after an update from 1.3.1, when the key isn’t sealed yet, and what its switch asks.
    private func updatedGallery(_ mode: String, _ lens: NSWindow, place: (NSWindow) -> Void) async {
        let keychain = PassingKeychain()
        try? keychain.set(Data((0..<32).map { _ in UInt8.random(in: 1...250) }), account: AppConstants.keychainAccount)
        let services = Simulation.services(keychain: keychain)
        await services.reloadAccount()
        let settings = SettingsWindowController(services: services)
        let window = settings.window
        window.level = Studio.level(2)
        window.orderFrontRegardless()
        await pause(500)
        place(window)
        await pause(500)
        photograph(window, lens, "settings-\(mode)-you-unsealed")
        func control(in view: NSView) -> NSSwitch? { view as? NSSwitch ?? view.subviews.lazy.compactMap(control).first }
        window.contentView.flatMap(control)?.performClick(nil)
        await pause(900)
        photograph(window, lens, "settings-\(mode)-you-question")
        if let question = window.attachedSheet { window.endSheet(question, returnCode: .cancel) } else { print("The switch asked nothing") }
        await pause(400)
        settings.window.close()
    }

    private func welcomeGallery(_ lens: NSWindow, place: (NSWindow) -> Void) async {
        for step in SetupView.Step.samples {
            let window = SetupWindowController(services: services, step: step.value) {}
            window.window.level = Studio.level(2)
            window.window.orderFrontRegardless()
            place(window.window)
            await pause(1200)
            // Private windows refuse to be photographed. These show a sample key.
            window.window.sharingType = .readOnly
            await pause(150)
            photograph(window.window, lens, "welcome-\(step.name)")
            window.window.close()
        }
    }

    /// Films the real thing: publish, flight and receipt.
    private func shotGallery(_ mode: String, _ lens: NSWindow, _ area: NSRect, on screen: NSScreen) async {
        services.onFlight = { [weak self] in self?.launch($0) }
        composer.prepareEditor()
        services.useRelays(for: .composer, true)
        composer.text = "One shot, many lights."
        composer.panel.place(on: screen)
        composer.panel.orderFrontRegardless()
        await pause(900)
        let bottom = composer.panel.frame.minY - 60
        let view = NSRect(x: area.minX, y: bottom, width: area.width, height: area.maxY - bottom)
        var film: [(Int, CGImage)] = []
        let start = ContinuousClock.now
        composer.publish()
        while ContinuousClock.now - start < .milliseconds(1500) {
            let time = Int((ContinuousClock.now - start) / .milliseconds(1))
            if let image = Studio.picture(of: view, below: lens) { film.append((time, image)) }
            await pause(8)
        }
        for (time, image) in film { Studio.save(image, "shot-\(mode)-" + String(format: "%04d", time)) }
        receipt.close()
        await pause(250)
    }
}

/// Something with text, colour and light behind the glass, or the picture in NOSTRBAR_BACKDROP
/// (a folder with light.jpg and dark.jpg).
private struct SampleDesktop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let folder = ProcessInfo.processInfo.environment["NOSTRBAR_BACKDROP"],
           let picture = NSImage(contentsOfFile: folder + (scheme == .dark ? "/dark.jpg" : "/light.jpg")) {
            Image(nsImage: picture).resizable().scaledToFill()
        } else {
            page
        }
    }

    private var page: some View {
        ZStack {
            LinearGradient(colors: scheme == .dark ? [.indigo, .black, .purple] : [.cyan.opacity(0.7), .white, .orange.opacity(0.6)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(alignment: .top, spacing: 60) {
                Text(String(repeating: "Notes and other stuff, transmitted by relays. ", count: 60))
                    .font(.system(size: 15)).padding(30).frame(width: 520)
                    .background(scheme == .dark ? Color(white: 0.13) : .white)
                Circle().fill(LinearGradient(colors: [.pink, .orange], startPoint: .top, endPoint: .bottom))
                    .frame(width: 420, height: 420).padding(.top, 90)
            }
        }
    }
}
#endif
