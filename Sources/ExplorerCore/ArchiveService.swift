import Foundation

public enum ArchiveFormat: String, Sendable, CaseIterable {
    case zip
    case sevenZip = "7z"

    public var fileExtension: String { rawValue }
}

/// The system tools behind Compress and Extract, and the checks on what they read and write. The
/// engine does the placing: nothing here touches anything outside a staging folder of its own.
public enum ArchiveService {
    private typealias FS = FileSystem

    static let ditto = "/usr/bin/ditto"
    static let bsdtar = "/usr/bin/bsdtar"

    /// Whether Extract applies, going by the name. Reads nothing.
    public static func isArchive(_ url: URL) -> Bool {
        ArchiveFormat(rawValue: url.pathExtension.lowercased()) != nil
    }

    /// Runs a tool to its end, its output and complaints going to files. `poll` is called about
    /// every 20 ms, and once right after the start; the tool is terminated once `isCancelled`.
    static func run(
        _ tool: String, _ arguments: [String], output: String, errors: String,
        isCancelled: () -> Bool, poll: () -> Void = {}
    ) throws {
        if isCancelled() { throw CancellationError() }
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        // Without a UTF-8 locale, as under launchd, bsdtar cannot handle non-ASCII names.
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "en_US.UTF-8"
        process.environment = environment

        for file in [output, errors] where !FileManager.default.createFile(atPath: file, contents: nil) {
            throw FS.Failure("A temporary file could not be made.")
        }
        let outputHandle = try FileHandle(forWritingTo: URL(filePath: output))
        defer { try? outputHandle.close() }
        let errorHandle = try FileHandle(forWritingTo: URL(filePath: errors))
        defer { try? errorHandle.close() }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outputHandle
        process.standardError = errorHandle

        try process.run()
        repeat {
            poll()
            if isCancelled() {
                stop(process)
                throw CancellationError()
            }
            if process.isRunning { Thread.sleep(forTimeInterval: 0.02) }
        } while process.isRunning
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let text = (try? String(decoding: Data(contentsOf: URL(filePath: errors)), as: UTF8.self)) ?? ""
            let lines = text.split(separator: "\n").suffix(3).joined(separator: "\n")
            throw FS.Failure(lines.isEmpty ? "The archive tool failed (\(process.terminationStatus))." : lines)
        }
    }

    private static func stop(_ process: Process) {
        process.terminate()
        let deadline = Date.now.addingTimeInterval(2)
        while process.isRunning, Date.now < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }

    private static func unsupported(_ path: String) -> Error {
        FS.Failure("\u{201C}\(FS.name(path))\u{201D} is not a zip or 7z archive.")
    }

    /// The format the first bytes promise. They alone do not settle what bsdtar will take the
    /// file for, so `checkFormat` has to agree.
    static func checkSignature(_ path: String) throws -> ArchiveFormat {
        let handle = try FileHandle(forReadingFrom: URL(filePath: path))
        defer { try? handle.close() }
        let head = [UInt8](try handle.read(upToCount: 6) ?? Data())
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) || head.starts(with: [0x50, 0x4B, 0x05, 0x06]) {
            return .zip
        }
        if head.starts(with: [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return .sevenZip }
        throw unsupported(path)
    }

    /// Refuses what bsdtar does not detect as a zip or 7z, going by the output of `bsdtar -tvv`:
    /// it reads other formats too, some of which can link to files elsewhere.
    static func checkFormat(_ verboseListing: String, of path: String) throws {
        let last = verboseListing.split(separator: "\n").last ?? ""
        guard last.hasPrefix("Archive Format: ZIP") || last.hasPrefix("Archive Format: 7-Zip") else {
            throw unsupported(path)
        }
    }

    /// Zip slip: refuses a `bsdtar -t` listing with a member that would land outside the
    /// folder it is extracted into.
    static func checkListing(_ listing: String) throws {
        for member in listing.split(separator: "\n") {
            // By bytes: a combining mark after a "/" makes one character of the two.
            let bytes = member.utf8
            if bytes.first == UInt8(ascii: "/")
                || bytes.split(separator: UInt8(ascii: "/")).contains(where: { $0.elementsEqual("..".utf8) }) {
                throw FS.Failure("The archive was not extracted: \u{201C}\(member)\u{201D} points outside it.")
            }
        }
    }

    /// Whether the symlink at `link`, somewhere below `root`, leads to a place below `root`.
    /// Links on the way are followed; what does not exist is taken as named.
    ///
    /// Paths are split by bytes, as the kernel does: a combining mark after a "/" makes one
    /// Swift character of the two.
    static func staysInside(_ link: String, root: String) -> Bool {
        let slash = UInt8(ascii: "/")
        func components(_ bytes: some Collection<UInt8>) -> [String] {
            bytes.split(separator: slash).map { String(decoding: $0, as: UTF8.self) }
        }
        var depth = 0
        var stack = components(link.utf8.dropFirst(root.utf8.count + 1))
        guard let name = stack.popLast() else { return false }

        func follow(_ name: String) -> Bool {
            var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
            let path = stack.reduce(root, FS.join) + "/" + name
            let length = readlink(path, &buffer, buffer.count)
            // Not a link, or not there at all.
            guard length >= 0 else {
                stack.append(name)
                return true
            }
            let target = buffer.prefix(length)
            depth += 1
            guard depth <= 32, length < buffer.count, target.first != slash else { return false }
            for part in components(target) where part.utf8.elementsEqual(".".utf8) == false {
                if part.utf8.elementsEqual("..".utf8) {
                    if stack.popLast() == nil { return false }
                } else if !follow(part) {
                    return false
                }
            }
            return true
        }
        return follow(name) && !stack.isEmpty
    }

    /// Whether everything `bsdtar -x` complained about is a name it could not write for want of
    /// knowing its code page. A bad checksum or a cut-off archive must not pass for that.
    static func isOnlyNameEncodingTrouble(_ complaints: String) -> Bool {
        let lines = complaints.split(separator: "\n")
            .filter { $0 != "bsdtar: Error exit delayed from previous errors." }
        return !lines.isEmpty && lines.allSatisfy { $0.hasSuffix(": Illegal byte sequence") }
    }

    /// Every symlink at or below `path`.
    static func symlinks(at path: String) throws -> [String] {
        let info = try FS.existingInfo(path)
        if info.st_mode & S_IFMT == S_IFLNK { return [path] }
        guard FS.isDirectory(info) else { return [] }
        return try FS.children(path).flatMap { try symlinks(at: FS.join(path, $0)) }
    }

    private static let quarantine = "com.apple.quarantine"

    /// What was downloaded stays marked once extracted, so that Gatekeeper still sees it.
    static func copyQuarantine(from archive: String, to path: String) throws {
        let size = getxattr(archive, quarantine, nil, 0, 0, 0)
        guard size > 0 else { return }
        var value = [UInt8](repeating: 0, count: size)
        guard getxattr(archive, quarantine, &value, size, 0, 0) == size else { return }

        func mark(_ path: String) throws {
            let info = try FS.existingInfo(path)
            if FS.isDirectory(info) {
                for name in try FS.children(path) { try mark(FS.join(path, name)) }
            }
            guard info.st_mode & S_IFMT != S_IFLNK else { return }
            // A read-only item refuses attributes until it is writable for a moment.
            let readOnly = info.st_mode & S_IWUSR == 0
            if readOnly { chmod(path, info.st_mode & 0o7777 | S_IWUSR) }
            defer { if readOnly { chmod(path, info.st_mode & 0o7777) } }
            guard setxattr(path, quarantine, value, value.count, 0, XATTR_NOFOLLOW) == 0 else {
                throw FS.Failure.posix()
            }
        }
        try mark(path)
    }
}
