import AppKit
import ExplorerCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private var browser: BrowserWindowController?
    /// One for the app, so that Undo covers what was done in any window.
    private let operations: OperationsController
    private let templates: TemplatesMenu
    /// One for the app: closing the window does not let the Mac sleep.
    private let keepAwake: KeepAwake
    private static let keepDisplayOnKey = "keepAwakeDisplayOn"

    init(options: LaunchOptions) {
        self.options = options
        let queue = options.copyRate.map(FileOperationQueue.init(copyBytesPerSecondForTesting:)) ?? FileOperationQueue()
        operations = OperationsController(playsSounds: !options.uiTest, queue: queue)
        templates = TemplatesMenu(directory: options.templatesDirectory)
        // A UI test holds no real assertion.
        keepAwake = KeepAwake(
            backend: options.uiTest ? RecordingPowerBackend(file: options.powerRecord) : IOKitPowerBackend()
        )
        if !options.uiTest { keepAwake.keepsDisplayOn = UserDefaults.standard.bool(forKey: Self.keepDisplayOnKey) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        switch options.appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }

        operations.onRunningChange = { [keepAwake] in keepAwake.operationsRunning = $0 }
        openBrowser(open: options.openPath)
        templates.load()
    }

    private func openBrowser(open: URL?) {
        // A UI test restores only from the throwaway suite it names, never the user's defaults.
        let defaults = options.uiTest ? options.stateSuite.flatMap { UserDefaults(suiteName: $0) } : .standard
        let browser = BrowserWindowController(
            open: open, persists: !options.uiTest, operations: operations, keepAwake: keepAwake,
            saver: defaults.map(WindowStateSaver.init), templates: templates, terminal: terminalLauncher()
        )
        if let window = browser.window {
            if options.uiTest {
                window.isRestorable = false
                window.setFrame(NSRect(x: 100, y: 100, width: 1200, height: 800), display: false)
            } else {
                window.center()
                window.setFrameAutosaveName("browser")
            }
        }
        browser.onClose = { [weak self, weak browser] in
            // Let go of it once it is done closing.
            Task { @MainActor in
                if let browser, self?.browser === browser { self?.browser = nil }
            }
        }
        browser.showWindow(nil)
        NSApp.activate()
        self.browser = browser
    }

    /// A UI test opens no terminal and reads no user default.
    private func terminalLauncher() -> TerminalLauncher {
        var launcher = TerminalLauncher()
        if options.uiTest {
            let chosen = options.terminalApp
            launcher.configured = { chosen }
            launcher.record = options.terminalRecord
        }
        return launcher
    }

    /// The Dock icon, or opening the app again, brings a window back. Where we were is restored;
    /// a UI test that keeps nothing goes back to where it started.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // The progress panel counts as a visible window, so it is the browser that is asked after.
        guard browser == nil || (browser?.window as? BrowserWindow)?.isClosed == true else { return true }
        openBrowser(open: options.uiTest && options.stateSuite == nil ? options.openPath : nil)
        return false
    }

    /// Quitting in the middle of an operation is asked about, and then waits for it to stop.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let count = operations.runningCount
        guard count > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = Self.quitQuestion(count)
        alert.informativeText = "What is not yet done stays where it is."
        let stop = alert.addButton(withTitle: "Stop and Quit")
        stop.setAccessibilityIdentifier("quitStop")
        stop.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel").setAccessibilityIdentifier("quitCancel")
        // Waiting for the answer, AppKit runs the loop in the modal panel mode.
        RunLoop.main.perform(inModes: [.default, .modalPanel]) { [operations] in
            MainActor.assumeIsolated {
                NSApp.activate()
                guard alert.runModal() == .alertFirstButtonReturn else {
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                Task {
                    await operations.stopAll()
                    sender.reply(toApplicationShouldTerminate: true)
                }
            }
        }
        return .terminateLater
    }

    static func quitQuestion(_ count: Int) -> String {
        count == 1 ? "Stop 1 operation and quit?" : "Stop \(count.formatted()) operations and quit?"
    }

    func applicationWillTerminate(_ notification: Notification) {
        browser?.saveState()
        if !options.uiTest { UserDefaults.standard.set(keepAwake.keepsDisplayOn, forKey: Self.keepDisplayOnKey) }
        keepAwake.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    private func makeMainMenu() -> NSMenu {
        let windowMenu = makeWindowMenu()
        let menu = NSMenu()
        for submenu in [makeAppMenu(), makeFileMenu(), makeEditMenu(), makeViewMenu(), windowMenu] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        NSApp.windowsMenu = windowMenu
        return menu
    }

    private func makeAppMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(
            withTitle: "About MacExplorer",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide MacExplorer",action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = menu.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h"
        )
        others.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(
            withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MacExplorer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    /// No targets: the actions reach the browser window through the responder chain.
    private func makeFileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        func add(
            _ title: String, _ action: Selector, to menu: NSMenu, key: String = "",
            modifiers: NSEvent.ModifierFlags = .command
        ) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
        }
        func submenu(_ title: String) -> NSMenu {
            let child = NSMenu(title: title)
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = child
            return child
        }
        add("New Folder", #selector(BrowserWindowController.menuNewFolder), to: menu, key: "n",
            modifiers: [.command, .shift])
        menu.addItem(withTitle: "New", action: nil, keyEquivalent: "").submenu = templates.menu
        menu.addItem(.separator())
        add("Open Terminal Here", #selector(BrowserWindowController.menuOpenTerminal), to: menu)
        add("Duplicate", #selector(BrowserWindowController.menuDuplicate), to: menu, key: "d")
        let f2 = String(UnicodeScalar(UInt16(NSF2FunctionKey)).map(Character.init) ?? " ")
        add("Rename", #selector(BrowserWindowController.menuRename), to: menu, key: f2, modifiers: [])
        let compress = submenu("Compress")
        add("Zip", #selector(BrowserWindowController.menuCompressZip), to: compress)
        add("7z", #selector(BrowserWindowController.menuCompress7z), to: compress)
        add("Extract", #selector(BrowserWindowController.menuExtract), to: menu)
        add("Merge Into\u{2026}", #selector(BrowserWindowController.menuMergeInto), to: menu)
        menu.addItem(.separator())
        // Backspace, which is how a menu names the Delete key.
        add("Move to Trash", #selector(BrowserWindowController.menuMoveToTrash), to: menu, key: "\u{8}")
        add("Delete Permanently", #selector(BrowserWindowController.menuDeletePermanently), to: menu,
            key: "\u{8}", modifiers: [.command, .option])
        return menu
    }

    /// No targets: the actions reach the browser window through the responder chain.
    private func makeViewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        let hidden = menu.addItem(
            withTitle: "Show Hidden Files",
            action: #selector(BrowserWindowController.toggleHiddenFiles), keyEquivalent: "."
        )
        hidden.keyEquivalentModifierMask = [.command, .shift]
        let sidebar = menu.addItem(
            withTitle: "Hide Sidebar",
            action: #selector(BrowserWindowController.toggleSidebarPane), keyEquivalent: "s"
        )
        sidebar.keyEquivalentModifierMask = [.control, .command]
        menu.addItem(.separator())
        for (title, action) in [
            ("Calculate All Sizes", #selector(BrowserWindowController.toggleAllSizes)),
            ("Show Project Badges", #selector(BrowserWindowController.toggleProjectBadges)),
            ("Item Check Boxes", #selector(BrowserWindowController.toggleItemCheckBoxes)),
            ("Apply This View to All Folders", #selector(BrowserWindowController.applyViewToAllFolders)),
            ("Reset This Folder\u{2019}s View", #selector(BrowserWindowController.resetFolderView)),
        ] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        }
        return menu
    }

    private func makeWindowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return menu
    }

    /// The text editing commands. They have no target, so they go to the first responder.
    private func makeEditMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = menu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let move = menu.addItem(
            withTitle: "Move Item Here", action: #selector(BrowserWindowController.menuPasteMove), keyEquivalent: "v"
        )
        move.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let invert = menu.addItem(
            withTitle: "Invert Selection",
            action: #selector(BrowserWindowController.menuInvertSelection), keyEquivalent: "i"
        )
        invert.keyEquivalentModifierMask = [.command, .control]
        return menu
    }
}
