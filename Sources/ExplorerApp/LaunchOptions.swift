import ExplorerCore
import Foundation

struct LaunchOptions {
    /// From `--open <path>`.
    let openPath: URL?
    /// `EXPLORER_UI_TEST=1`: fixed window frame and no state restore.
    let uiTest: Bool
    /// `EXPLORER_APPEARANCE=light|dark`, in UI tests only: the app's own look, not the system's.
    let appearance: String?
    /// `EXPLORER_STATE_SUITE=<name>`, in UI tests only: the defaults suite that where we were is
    /// restored from and saved to.
    let stateSuite: String?
    /// `EXPLORER_UI_COPY_RATE=<bytes per second>`, in UI tests only: copies are slowed to it, and
    /// nothing is cloned.
    var copyRate: Int?
    /// Where New finds its templates. A UI test never uses the user's folder:
    /// `EXPLORER_TEMPLATES_DIR` names one, else a temporary one does.
    var templatesDirectory = Templates.defaultDirectory

    static func parse(_ args: [String], env: [String: String]) -> LaunchOptions {
        var openPath: URL?
        if let flag = args.firstIndex(of: "--open"), flag + 1 < args.count {
            let path = (args[flag + 1] as NSString).expandingTildeInPath
            openPath = URL(filePath: path, directoryHint: .isDirectory)
        }
        let uiTest = env["EXPLORER_UI_TEST"] == "1"
        var options = LaunchOptions(
            openPath: openPath, uiTest: uiTest, appearance: uiTest ? env["EXPLORER_APPEARANCE"] : nil,
            stateSuite: uiTest ? env["EXPLORER_STATE_SUITE"] : nil
        )
        if uiTest {
            options.copyRate = env["EXPLORER_UI_COPY_RATE"].flatMap(Int.init)
            let temporary = FileManager.default.temporaryDirectory
                .appending(path: "MacExplorer-uitest-templates", directoryHint: .isDirectory)
            options.templatesDirectory = env[Templates.environmentKey]?.isEmpty == false
                ? Templates.directory(environment: env) : temporary
        }
        return options
    }
}
