import Foundation
import Testing
import ExplorerCore

private let externalVolume: URL? = FileManager.default
    .mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes)?
    .first { $0.path.hasPrefix("/Volumes/") }

private func volumeName(_ url: URL) throws -> String {
    try #require(try url.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName)
}

private enum Kind { case directory, file, invalid }

private func expect(
    _ text: String, in base: URL, resolvesTo kind: Kind, at expected: URL? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let (found, url): (Kind, URL?) = switch PathParser.resolve(text, relativeTo: base) {
    case .directory(let url): (.directory, url)
    case .file(let url): (.file, url)
    case .invalid: (.invalid, nil)
    }
    #expect(found == kind, sourceLocation: sourceLocation)
    #expect(url?.standardizedFileURL.path == expected?.standardizedFileURL.path, sourceLocation: sourceLocation)
}

@Suite struct PathParserTests {
    @Test func resolveTilde() {
        let base = URL(filePath: "/usr")
        expect("~/", in: base, resolvesTo: .directory, at: .homeDirectory)
        expect("~", in: base, resolvesTo: .directory, at: .homeDirectory)
    }

    @Test func resolveRelative() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let sub = try tmp.dir("sub")

        expect("sub", in: tmp.url, resolvesTo: .directory, at: sub)
        expect("..", in: sub, resolvesTo: .directory, at: tmp.url)
        expect("/usr", in: tmp.url, resolvesTo: .directory, at: URL(filePath: "/usr"))
    }

    @Test func resolveDotDotIsLexical() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.dir("other")
        try tmp.dir("other/target")
        try tmp.dir("other/target/sub")
        let link = try tmp.symlink("link", to: "other/target")

        expect("link/sub/..", in: tmp.url, resolvesTo: .directory, at: link)
        expect("link/./sub/../..", in: tmp.url, resolvesTo: .directory, at: tmp.url)
        expect("..", in: link, resolvesTo: .directory, at: tmp.url)
        expect(tmp.url.path + "/link/sub/..", in: URL(filePath: "/"), resolvesTo: .directory, at: link)
    }

    @Test func resolveTrailingSlashAndSpaces() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let sub = try tmp.dir("sub")
        let file = try tmp.file("a.txt")

        expect("  sub/ \n", in: tmp.url, resolvesTo: .directory, at: sub)
        expect("a.txt/", in: tmp.url, resolvesTo: .file, at: file)
    }

    @Test func resolveFile() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let file = try tmp.file("a.txt")

        expect("a.txt", in: tmp.url, resolvesTo: .file, at: file)
    }

    @Test func resolvePackageIsFile() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let app = try tmp.dir("Foo.app")

        expect("Foo.app", in: tmp.url, resolvesTo: .file, at: app)
    }

    @Test func resolveMissing() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        try tmp.symlink("dangling", to: "nowhere")

        expect("missing", in: tmp.url, resolvesTo: .invalid)
        expect("dangling", in: tmp.url, resolvesTo: .invalid)
        expect("   ", in: tmp.url, resolvesTo: .invalid)
    }

    @Test func segmentsOfRootIsVolumeOnly() throws {
        let root = URL(filePath: "/")

        let segments = PathParser.segments(for: root)

        #expect(segments.count == 1)
        #expect(segments.first?.title == (try volumeName(root)))
        #expect(segments.first?.url.path == "/")
    }

    @Test func segmentsOfHome() throws {
        let home = URL.homeDirectory

        let segments = PathParser.segments(for: home)

        #expect(segments.first?.title == (try volumeName(URL(filePath: "/"))))
        #expect(segments.last?.title == home.lastPathComponent)
        #expect(segments.last?.url.path == home.path)
        #expect(segments.count == home.pathComponents.count)
    }

    @Test func segmentTitlesShowColonAsSlash() throws {
        let tmp = try TempDir()
        defer { tmp.remove() }
        let odd = try tmp.dir("a:b")

        #expect(PathParser.segments(for: odd).last?.title == "a/b")
    }

    @Test func volumeRootOfHomeIsStartupVolume() throws {
        let root = try #require(PathParser.volumeRoot(for: .homeDirectory))

        #expect(root.url.path == "/")
        #expect(root.name == (try volumeName(URL(filePath: "/"))))
    }

    @Test func segmentsUseVolumeRoot() throws {
        let home = URL.homeDirectory
        let root = try #require(PathParser.volumeRoot(for: home))

        #expect(PathParser.segments(for: home).first?.url == root.url)
    }

    /// A folder under /Volumes that is not a mounted volume is a plain folder of the startup volume.
    @Test func segmentsOfMissingVolumeStartAtStartupVolume() throws {
        let segments = PathParser.segments(for: URL(filePath: "/Volumes/NoSuchDisk/x"))

        #expect(segments.map(\.title).dropFirst() == ["Volumes", "NoSuchDisk", "x"])
        #expect(segments.map { $0.url.path } == ["/", "/Volumes", "/Volumes/NoSuchDisk", "/Volumes/NoSuchDisk/x"])
    }

    @Test(.enabled(if: externalVolume != nil, "no external volume mounted"))
    func segmentsOnExternalVolume() throws {
        let volume = try #require(externalVolume)

        let segments = PathParser.segments(for: volume.appending(path: "x"))

        #expect(segments.count == 2)
        #expect(segments.first?.url.path == volume.path)
        #expect(segments.first?.title == (try volumeName(volume)))
    }
}
