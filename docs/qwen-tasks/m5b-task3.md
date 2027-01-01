# M5b Task 3: Get Info core, as four small steps

Do **one step per Cline chat**. Each step ends with `make test` passing, one commit and a short update to `docs/HANDOFF.md` ("Task 3 step N done"). This task is all ExplorerCore logic with unit tests: there are no UI changes and `make ui-check` isn't needed.

Rules for every step (on top of `AGENTS.md`):
- Write the test file first, run `make test`, and see it fail to compile or fail. Then write the code.
- After every file edit, run `swift build 2>&1 | grep error:` and fix what it reports before going on.
- Tests create files only in a fresh temp folder (`FileManager.default.temporaryDirectory` + UUID) and remove it at the end. Never touch any other path.
- Use Swift Testing (`import Testing`, `@Test`, `#expect`), like the existing files in `Tests/ExplorerCoreTests/`.
- Paste the `✔ Test run with N tests` lines in your report. The count must go **up** from the previous step. It's 373 at the start of step 1.
- Commit only the files you touched, by path. End the message with `Co-Authored-By: Qwen4 35B (local) <noreply@localhost>`.

---

## Step 1: FileHasher

**Create** `Sources/ExplorerCore/FileHasher.swift` and `Tests/ExplorerCoreTests/FileHasherTests.swift`.

```swift
public enum HashAlgorithm: String, CaseIterable, Sendable { case sha256, md5, sha1, sha512 }

public enum FileHasher {
    /// Lowercase hex digests. Reads the file in 1 MiB chunks; checks Task.isCancelled between chunks
    /// and throws CancellationError. `progress` gets bytes read so far.
    public static func hash(url: URL, algorithms: Set<HashAlgorithm>,
                            progress: @Sendable (Int64) -> Void = { _ in }) async throws -> [HashAlgorithm: String]
}
```
- Use CryptoKit: `SHA256`, `SHA512`, `Insecure.MD5`, `Insecure.SHA1`. Read with `FileHandle(forReadingFrom:)` and `read(upToCount: 1 << 20)`.
- Refuse a folder: throw `CocoaError(.fileReadUnsupportedScheme)` (or any error). Don't hash folders.

**Tests (exact values):**
- A file containing `abc`:
  - sha256 = `ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad`
  - md5 = `900150983cd24fb0d6963f7d28e17f72`
  - sha1 = `a9993e364706816aba3e25717850c26c9cd0d89d`
  - sha512 starts with `ddaf35a193617aba`
- An empty file: sha256 = `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`.
- A 3 MiB file (bytes `0..255` repeated): the result is the same as `SHA256.hash(data:)` of the whole `Data`, and `progress`'s last value == 3·1048576.
- Asking only for `[.md5]` returns a dictionary with exactly one key.
- A folder throws.

Commit: `feat(core): FileHasher — SHA-256, MD5, SHA-1, SHA-512 in 1 MiB chunks`

---

## Step 2: ExtendedAttributes (read side)

**Create** `Sources/ExplorerCore/ExtendedAttributes.swift` and `Tests/ExplorerCoreTests/ExtendedAttributesTests.swift`.

```swift
public enum ExtendedAttributes {
    public static func names(of url: URL) throws -> [String]          // sorted; listxattr with XATTR_NOFOLLOW
    public static func value(_ name: String, of url: URL) throws -> Data? // nil if absent (errno ENOATTR)
    /// Readable text for the well-known ones, else UTF-8 text if it decodes, else hex like "0a 1b …".
    public static func display(_ name: String, _ data: Data) -> String
}
```
- Use `listxattr` / `getxattr` from Darwin, always with `XATTR_NOFOLLOW`. Call each once with a nil buffer to get the size, then again with a buffer.
- In `display`:
  - `com.apple.quarantine`: show the text as is.
  - `com.apple.metadata:kMDItemWhereFroms`: a binary plist array of strings. Decode it with `PropertyListSerialization` and join with `\n`.
  - `com.apple.metadata:_kMDItemUserTags`: also a plist string array. Strip the `\n<digit>` colour suffix from each.
  - `com.apple.FinderInfo`: hex.
- **No write functions in this step.**

**Tests:**
- Set an attribute with Darwin `setxattr` in the test itself (`"com.macexplorer.test"`, `"hello"`). Then:
  - `names` contains it.
  - `value` == `"hello"` data.
  - `display` == `"hello"`.
- `value` of a missing name is `nil`, not a throw.
- A wherefroms plist of `["https://a.example/x", "https://a.example/"]` displays as the two URLs on two lines.
- On a symlink pointing to a file that has the attribute, `names(of: link)` does **not** contain it (proves NOFOLLOW).
- Bytes `[0xff, 0x00, 0x10]` display as `ff 00 10`.

Commit: `feat(core): read and decode extended attributes`

---

## Step 3: PermissionInfo (read only)

**Create** `Sources/ExplorerCore/PermissionInfo.swift` and `Tests/ExplorerCoreTests/PermissionInfoTests.swift`.

```swift
public enum Access: String, Sendable { case readWrite = "Read & Write", readOnly = "Read only", writeOnly = "Write only", none = "No Access" }

public struct PermissionInfo: Sendable, Equatable {
    public let owner: String, group: String      // names via getpwuid / getgrgid; the number as a string if unknown
    public let mode: UInt16                      // st_mode & 0o7777
    public let hasACL: Bool
    public var ownerAccess: Access { get }       // from the r/w bits of each triple
    public var groupAccess: Access { get }
    public var everyoneAccess: Access { get }
    public var unixString: String { get }        // e.g. "rwxr-xr-x" (9 chars; s/t for setuid/setgid/sticky like ls)
    public var octal: String { get }             // e.g. "755" (or "4755" when a special bit is set)
    public static func read(_ url: URL) throws -> PermissionInfo   // lstat, not stat
}
```
- `hasACL`: `acl_get_link_np(path, ACL_TYPE_EXTENDED)` returns non-nil → true (then `acl_free`). Listing individual ACL entries is **not** needed yet.

**Tests:**
- chmod a temp file to `0o644`: `unixString == "rw-r--r--"`, `octal == "644"`, owner access `.readWrite`, group and everyone `.readOnly`.
- `0o600`: everyone `.none`. `0o755` on a folder: `"rwxr-xr-x"`.
- Build a `PermissionInfo` directly with mode `0o4755`: `unixString == "rwsr-xr-x"`, `octal == "4755"`. Add a `public init(owner:group:mode:hasACL:)` for this.
- `owner` of a file you create == `NSUserName()`.

Commit: `feat(core): read permissions — owner, group, access per row, unix and octal`

---

## Step 4: setXattr / removeXattr with undo

**Modify** `Sources/ExplorerCore/FileOperation.swift`, `Sources/ExplorerCore/FileOperationEngine.swift`, `Sources/ExplorerCore/ExtendedAttributes.swift`. **Test** in `Tests/ExplorerCoreTests/ExtendedAttributesTests.swift`.

- **Append** (never reorder) to `FileOperation`: `case setXattr(URL, name: String, value: Data)` and `case removeXattr(URL, name: String)`.
- **Append** to `UndoStep`: `case restoreXattr(URL, name: String, previous: Data?)`. `nil` means "it didn't exist, so remove it on undo".
- **Copy the existing `setTags` / `restoreTags` code paths exactly** (see `FileOperationEngine.swift`: `case let .setTags` near line 81, the partial-result filter near line 120, the undo near line 273, `setTags(_:)` near line 1136, the title near line 1559). Also copy the identity check in `FileOperation.swift` near line 103, so undo refuses if the file was replaced.
  - **Read the old value before writing** and record it.
  - **Title:** "Extended Attribute".
- In `ExtendedAttributes`, add `internal static func write(...)` / `remove(...)` using `setxattr` / `removexattr` with `XATTR_NOFOLLOW`. The engine calls these. Nothing else may write xattrs.
- Let the compiler find every `switch` you must extend (`swift build 2>&1 | grep error:`). Don't add a `default:` to silence it.

**Tests** (use the engine the same way `TagStoreTests` / `FileOperationTests` do):
- **setXattr then undo:**
  - on a file that had no such attribute, the attribute is gone again
  - on a file that had `"old"`, it's back to `"old"`
- **removeXattr then undo:** the value is back.
- **Redo after undo:** the new value is there again.
- **Swapped file:** if the file is replaced by another file with the same name between do and undo, undo fails and doesn't write.

Commit: `feat(core): set and remove extended attributes, undoable`. Then tick Task 3 in `docs/superpowers/plans/2026-12-31-m5b-panes-info-search.md` and update HANDOFF: "Next: Task 4 (Get Info panel)".

---

## If you get stuck
If the same error survives two fix attempts, stop. Write in HANDOFF what you tried and the exact error, commit what compiles (or nothing), and report. Don't delete or rewrite existing tests to make things pass.
