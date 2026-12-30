import AppKit

/// Timing lines for `make bench`, on stderr. Exists only when `EXPLORER_BENCH=1`.
@MainActor final class BenchProbe {
    /// Goes to another folder, as a user of the running app would.
    var navigate: ((URL) -> Void)?

    /// The folder to measure, opened once the launch has settled.
    private let target = ProcessInfo.processInfo.environment["EXPLORER_BENCH_NAV"]
    /// When the navigation to `target` was asked for.
    private var navigationStart: Date?
    private var didReportLaunch = false

    init?() {
        guard ProcessInfo.processInfo.environment["EXPLORER_BENCH"] == "1" else { return nil }
        emit("pid=\(getpid())")
    }

    /// The window has just been given a listing: of names first, then with metadata.
    func listed(detailed: Bool, in window: NSWindow) {
        guard window.isVisible else { return emit("error=window_not_visible") }
        // Lay out, draw and commit now, so the time includes getting the rows on screen.
        window.layoutIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        if let navigationStart {
            emit(detailed ? "metadata_ms" : "firstpaint_ms", since: navigationStart)
        } else if !detailed {
            if !didReportLaunch, let processStart = Self.processStart() {
                emit("launch_ms", since: processStart)
                // Which folder, so that a restore that did not happen is not measured as one.
                emit("title=\(window.title)")
            }
            didReportLaunch = true
        } else {
            navigateLater()
        }
    }

    private func navigateLater() {
        guard let target else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            navigationStart = Date()
            navigate?(URL(filePath: target, directoryHint: .isDirectory))
        }
    }

    private func emit(_ metric: String, since start: Date) {
        emit("\(metric)=\(String(format: "%.1f", Date().timeIntervalSince(start) * 1000))")
    }

    private func emit(_ line: String) {
        fputs("BENCH \(line)\n", stderr)
    }

    private static func processStart() -> Date? {
        var request = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&request, u_int(request.count), &info, &size, nil, 0) == 0 else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
    }
}
