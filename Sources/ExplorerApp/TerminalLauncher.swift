import AppKit
import ExplorerCore

/// Open Terminal Here: the terminal app, from the `terminalApp` user default, asked to open a folder.
@MainActor struct TerminalLauncher {
    static let defaultsKey = "terminalApp"
    static let defaultBundleID = "com.apple.Terminal"

    struct NotInstalled: LocalizedError {
        let bundleID: String
        var errorDescription: String? { "No application with the identifier \u{201C}\(bundleID)\u{201D} was found." }
    }

    /// The bundle identifier the user has chosen, if any.
    var configured: () -> String? = { UserDefaults.standard.string(forKey: TerminalLauncher.defaultsKey) }
    var applicationURL: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    /// In UI tests the request is written here, and no terminal is opened.
    var record: URL?

    var bundleID: String {
        configured().flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultBundleID
    }

    func resolve() throws -> URL {
        guard let url = applicationURL(bundleID) else { throw NotInstalled(bundleID: bundleID) }
        return url
    }

    /// `failed` is told why, if the folder could not be opened.
    func open(_ folder: URL, failed: @escaping @MainActor (String) -> Void) {
        let application: URL
        do {
            application = try resolve()
        } catch {
            return failed(error.localizedDescription)
        }
        if let record {
            let line = "\(bundleID)\t\(folder.lexicalPath)\n"
            Task.detached { try? Data(line.utf8).write(to: record, options: .atomic) }
            return
        }
        NSWorkspace.shared.open(
            [folder], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration()
        ) { _, error in
            guard let message = error?.localizedDescription else { return }
            Task { @MainActor in failed(message) }
        }
    }
}
