import Foundation
import IOKit.pwr_mgt

/// What the Mac is kept from doing while it idles.
public enum PowerAssertionKind: String, Sendable, CaseIterable {
    case system = "PreventUserIdleSystemSleep"
    case display = "PreventUserIdleDisplaySleep"
}

/// Makes and releases power assertions.
@MainActor public protocol PowerAssertionBackend: AnyObject {
    /// Nil if the assertion was refused.
    func create(_ kind: PowerAssertionKind) -> UInt32?
    func release(_ id: UInt32)
}

/// The real thing. The system releases what a process holds when it goes, however it goes.
public final class IOKitPowerBackend: PowerAssertionBackend {
    public init() {}

    public func create(_ kind: PowerAssertionKind) -> UInt32? {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kind.rawValue as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "MacExplorer Keep Awake" as CFString, &id
        )
        return result == kIOReturnSuccess ? id : nil
    }

    public func release(_ id: UInt32) {
        IOPMAssertionRelease(id)
    }
}

/// For tests: holds nothing, and remembers what would be held. With a file, writes there the kinds
/// held, a line each, at every change.
public final class RecordingPowerBackend: PowerAssertionBackend {
    private let file: URL?
    private var lastID: UInt32 = 0
    private var assertions: [UInt32: PowerAssertionKind] = [:]
    public var held: [PowerAssertionKind] {
        PowerAssertionKind.allCases.flatMap { kind in assertions.values.filter { $0 == kind } }
    }

    public init(file: URL? = nil) {
        self.file = file
    }

    public func create(_ kind: PowerAssertionKind) -> UInt32? {
        lastID += 1
        assertions[lastID] = kind
        record()
        return lastID
    }

    public func release(_ id: UInt32) {
        assertions[id] = nil
        record()
    }

    private func record() {
        guard let file else { return }
        try? held.map { $0.rawValue + "\n" }.joined().write(to: file, atomically: true, encoding: .utf8)
    }
}

/// How long to stay awake.
public enum KeepAwakeMode: CaseIterable, Sendable {
    case indefinitely, quarterHour, oneHour, twoHours, fourHours, untilOperationsFinish

    /// Nil if no time ends it.
    public var duration: Duration? {
        switch self {
        case .indefinitely, .untilOperationsFinish: nil
        case .quarterHour: .seconds(15 * 60)
        case .oneHour: .seconds(60 * 60)
        case .twoHours: .seconds(2 * 60 * 60)
        case .fourHours: .seconds(4 * 60 * 60)
        }
    }
}

/// The keep-awake switch: holds power assertions while it is on.
@MainActor public final class KeepAwake {
    private let backend: any PowerAssertionBackend
    private let wait: @Sendable (Duration) async throws -> Void
    private var assertions: [PowerAssertionKind: UInt32] = [:]
    private var expiry: Task<Void, Never>?
    /// Nil while off.
    public private(set) var mode: KeepAwakeMode?
    /// Told when `mode` or `keepsDisplayOn` changes.
    public var onChange: (() -> Void)?

    public var isOn: Bool { mode != nil }

    /// Off, only idle system sleep is prevented.
    public var keepsDisplayOn = false {
        didSet {
            guard keepsDisplayOn != oldValue else { return }
            apply()
            onChange?()
        }
    }

    /// Whether any file operation is running. The last one ending turns off "until they finish".
    public var operationsRunning = false {
        didSet {
            if !operationsRunning, mode == .untilOperationsFinish { stop() }
        }
    }

    public init(
        backend: any PowerAssertionBackend,
        wait: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.backend = backend
        self.wait = wait
    }

    /// Turns it on, or changes how long for. "Until operations finish" with none running turns it off.
    public func start(_ mode: KeepAwakeMode) {
        guard mode != .untilOperationsFinish || operationsRunning else { return stop() }
        expiry?.cancel()
        expiry = nil
        self.mode = mode
        apply()
        if let duration = mode.duration {
            expiry = Task { [weak self, wait] in
                guard (try? await wait(duration)) != nil, !Task.isCancelled else { return }
                self?.stop()
            }
        }
        onChange?()
    }

    public func stop() {
        expiry?.cancel()
        expiry = nil
        guard mode != nil else { return }
        mode = nil
        apply()
        onChange?()
    }

    public func toggle() {
        if isOn { stop() } else { start(.indefinitely) }
    }

    /// Holds what the state asks for, and nothing else.
    private func apply() {
        for kind in PowerAssertionKind.allCases {
            let wanted = isOn && (kind == .system || keepsDisplayOn)
            if wanted, assertions[kind] == nil {
                assertions[kind] = backend.create(kind)
            } else if !wanted, let id = assertions.removeValue(forKey: kind) {
                backend.release(id)
            }
        }
    }
}
