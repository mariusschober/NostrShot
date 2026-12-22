import AppKit

@main
enum NostrBarApp {
    // A separate QA bundle can run the packaged checks from Finder without
    // opening the user's identity, registering shortcuts, or using relays.
    static var isolatedCheck: Bool { Bundle.main.bundleIdentifier == "com.nostrbar.app.smoketest" }
    static var smoke: Bool { isolatedCheck || CommandLine.arguments.contains("--smoke-settings") }

    static func main() {
        if CommandLine.arguments.contains("--version") {
            print(AppConstants.version)
            return
        }
        // Single-instance guard: prevent duplicate menu-bar processes
        // (~/Projects/NostrShot/build vs /Applications) doubling resident memory.
        let bundleID = AppConstants.bundleIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        // If another instance is already running, activate it and exit.
        if !smoke, running.filter({ $0.processIdentifier != NSRunningApplication.current.processIdentifier }).first != nil {
            // Best-effort activation of existing instance; exit duplicate.
            for app in running where app.processIdentifier != NSRunningApplication.current.processIdentifier {
                app.activate(options: [])
                break
            }
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
