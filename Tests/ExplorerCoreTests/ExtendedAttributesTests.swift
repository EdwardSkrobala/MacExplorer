import Foundation
import Testing
import Darwin
@testable import ExplorerCore

@Suite struct ExtendedAttributesTests {
    /// Sets an attribute directly — allowed in tests, in a temp folder only.
    private func set(_ name: String, _ value: Data, on url: URL) throws {
        let result = value.withUnsafeBytes { raw in
            Darwin.setxattr(url.path(percentEncoded: false), name, raw.baseAddress, value.count, 0, 0)
        }
        #expect(result == 0, "setxattr failed: \(String(cString: strerror(errno)))")
    }

    @Test func setThenReadBack() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("f")
        try set("com.macexplorer.test", Data("hello".utf8), on: file)

        #expect(try ExtendedAttributes.names(of: file).contains("com.macexplorer.test"))
        #expect(try ExtendedAttributes.value("com.macexplorer.test", of: file) == Data("hello".utf8))
        #expect(ExtendedAttributes.display("com.macexplorer.test", Data("hello".utf8)) == "hello")
    }

    @Test func missingAttributeIsNilNotAThrow() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("f")

        #expect(try ExtendedAttributes.value("com.macexplorer.absent", of: file) == nil)
    }

    @Test func whereFromsDisplayAsTwoLines() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("f")
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["https://a.example/x", "https://a.example/"], format: .binary, options: 0)
        try set("com.apple.metadata:kMDItemWhereFroms", plist, on: file)

        #expect(try ExtendedAttributes.value("com.apple.metadata:kMDItemWhereFroms", of: file) == plist)
        #expect(
            ExtendedAttributes.display("com.apple.metadata:kMDItemWhereFroms", plist)
                == "https://a.example/x\nhttps://a.example/")
    }

    @Test func userTagsStripTheColourSuffix() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("f")
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["Work\n0", "Personal\n1"], format: .binary, options: 0)
        try set("com.apple.metadata:_kMDItemUserTags", plist, on: file)

        let value = try ExtendedAttributes.value("com.apple.metadata:_kMDItemUserTags", of: file)
        #expect(
            ExtendedAttributes.display("com.apple.metadata:_kMDItemUserTags", value ?? Data())
                == "Work\nPersonal")
    }

    /// XATTR_NOFOLLOW: the link's own names, never the target's.
    @Test func symlinkDoesNotExposeTargetAttributes() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("target")
        try set("com.macexplorer.test", Data("hello".utf8), on: file)
        let link = try tmp.symlink("link", to: "target")

        #expect(try !ExtendedAttributes.names(of: link).contains("com.macexplorer.test"))
    }

    @Test func binaryBytesDisplayAsHex() {
        #expect(ExtendedAttributes.display("com.macexplorer.test", Data([0xff, 0x00, 0x10])) == "ff 00 10")
    }
}