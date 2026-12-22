import AppKit

/// Accessory apps have no storyboard main menu. AppKit still needs its key
/// equivalents to route edits to the active editor, including field editors.
@MainActor
enum EditingMenu {
    static func install(settings: Selector, target: AnyObject) {
        let main = NSMenu()
        let application = NSMenu(title: AppConstants.productName)
        application.addItem(withTitle: "Settings…", action: settings, keyEquivalent: ",").target = target
        application.addItem(.separator())
        application.addItem(withTitle: "Quit "+AppConstants.productName, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: application.title, action: nil, keyEquivalent: "").submenu = application

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Paste and Match Style", action: #selector(NSTextView.pasteAsPlainText(_:)),
                     keyEquivalent: "v").keyEquivalentModifierMask = [.command, .option, .shift]
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        main.addItem(withTitle: window.title, action: nil, keyEquivalent: "").submenu = window
        NSApp.mainMenu = main
    }
}
