import Foundation

struct LaunchOptions {
    /// From `--open <path>`.
    let openPath: URL?
    /// `EXPLORER_UI_TEST=1`: fixed window frame and no state restore.
    let uiTest: Bool

    static func parse(_ args: [String], env: [String: String]) -> LaunchOptions {
        var openPath: URL?
        if let flag = args.firstIndex(of: "--open"), flag + 1 < args.count {
            let path = (args[flag + 1] as NSString).expandingTildeInPath
            openPath = URL(filePath: path, directoryHint: .isDirectory)
        }
        return LaunchOptions(openPath: openPath, uiTest: env["EXPLORER_UI_TEST"] == "1")
    }
}
