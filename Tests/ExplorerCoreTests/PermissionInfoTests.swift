import Foundation
import Testing
import Darwin
@testable import ExplorerCore

@Suite struct PermissionInfoTests {
    private func setMode(_ mode: mode_t, _ url: URL) throws {
        let result = Darwin.chmod(url.path(percentEncoded: false), mode)
        #expect(result == 0, "chmod failed: \(String(cString: strerror(errno)))")
    }

    @Test func mode644RowsAndStrings() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("f")
        try setMode(0o644, file)

        let info = try PermissionInfo.read(file)
        #expect(info.unixString == "rw-r--r--")
        #expect(info.octal == "644")
        #expect(info.ownerAccess == .readWrite)
        #expect(info.groupAccess == .readOnly)
        #expect(info.everyoneAccess == .readOnly)
    }

    @Test func mode600EveryoneHasNoAccess() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("f")
        try setMode(0o600, file)

        let info = try PermissionInfo.read(file)
        #expect(info.everyoneAccess == .none)
        #expect(info.unixString == "rw-------")
    }

    @Test func folder755IsExecutable() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let folder = try tmp.dir("folder")
        try setMode(0o755, folder)

        let info = try PermissionInfo.read(folder)
        #expect(info.unixString == "rwxr-xr-x")
    }

    /// Built directly, no filesystem: the setuid bit shows as "s" and leads the octal.
    @Test func setuidBuiltDirectly() {
        let info = PermissionInfo(owner: "u", group: "g", mode: 0o4755, hasACL: false)
        #expect(info.unixString == "rwsr-xr-x")
        #expect(info.octal == "4755")
    }

    @Test func ownerIsTheCurrentUser() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("f")

        let info = try PermissionInfo.read(file)
        #expect(info.owner == NSUserName())
    }
}