import PlatenCore
import XCTest

/// The folder fan finds a book's saved cover under the same key the
/// folder view saved it under, whichever form its path takes. On iOS every
/// folder is under "/private/var", which the saved key leaves out; the fan
/// kept it, found no covers, and showed the folder glyph (9 Dec 2026).
final class FolderFanKeyTests: XCTestCase {
    func testTheFanFindsCoversSavedUnderTheTidiedPath() throws {
        // The Mac's temporary folder is under /var, which is /private/var:
        // the same two forms as an iPhone's folders.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FanKey-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Book.epub")
        try Data("not really a book".utf8).write(to: file)
        let values = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(try XCTUnwrap(values.fileSize))
        let modified = try XCTUnwrap(values.contentModificationDate)

        let plain = file.path.hasPrefix("/private/") ? String(file.path.dropFirst("/private".count)) : file.path
        XCTAssertTrue(plain.hasPrefix("/var/"), "this test needs a folder under /var: \(plain)")
        for path in [plain, "/private" + plain] {
            let url = URL(fileURLWithPath: path)
            // The key the folder view saved the cover under.
            let saved = try XCTUnwrap(CoverCache.key(for: url))
            var entry = FolderEntry(url: url, name: "Book", kind: .book)
            entry.size = size
            entry.modified = modified
            XCTAssertEqual(FolderFans.coverKey(for: entry), saved, path)
        }
    }

    func testABookStillInICloudUsesItsThumbnailsKey() {
        var entry = FolderEntry(url: URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/x/Book.epub"),
                                name: "Book", kind: .book)
        entry.isDownloaded = false
        XCTAssertEqual(FolderFans.coverKey(for: entry),
                       CoverCache.key(path: "icloud-thumbnail:/var/mobile/Library/Mobile Documents/x/Book.epub",
                                      size: 0, modified: .distantPast))
    }
}
