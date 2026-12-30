import AppKit

/// Timing lines for `make bench`, on stderr. Exists only when `EXPLORER_BENCH=1`.
@MainActor final class BenchProbe {
    /// When the folder the window opens with began to load.
    private let loadStart = Date()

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
        if detailed {
            emit("metadata_ms", since: loadStart)
        } else {
            if let processStart = Self.processStart() { emit("launch_ms", since: processStart) }
            emit("firstpaint_ms", since: loadStart)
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
