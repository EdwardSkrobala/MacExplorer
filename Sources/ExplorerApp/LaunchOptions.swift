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
    /// `EXPLORER_UI_MERGE_SOURCE` and `EXPLORER_UI_MERGE_TARGET`, in UI tests only: a merge to
    /// start with, as nothing in the app merges folders yet.
    var merge: (source: URL, target: URL)?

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
            if let source = env["EXPLORER_UI_MERGE_SOURCE"], let target = env["EXPLORER_UI_MERGE_TARGET"] {
                options.merge = (
                    URL(filePath: source, directoryHint: .isDirectory), URL(filePath: target, directoryHint: .isDirectory)
                )
            }
        }
        return options
    }
}
