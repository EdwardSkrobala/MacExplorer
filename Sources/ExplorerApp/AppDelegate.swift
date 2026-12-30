import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private var browser: BrowserWindowController?

    init(options: LaunchOptions) {
        self.options = options
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()

        let browser = BrowserWindowController(
            start: options.openPath ?? .homeDirectory, persists: !options.uiTest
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
        browser.showWindow(nil)
        NSApp.activate()
        self.browser = browser
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    private func makeMainMenu() -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Explorer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        let menu = NSMenu()
        menu.addItem(appItem)
        return menu
    }
}
