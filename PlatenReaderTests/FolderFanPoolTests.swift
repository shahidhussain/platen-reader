import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PlatenReader

/// A folder's fan can always be drawn from covers its grid has shown, even
/// when the system has emptied the caches (12 Dec 2026): the folder glyph is
/// for folders never seen.
final class FolderFanPoolTests: XCTestCase {
    private var folder: URL!
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("fan-pool-\(UUID().uuidString)", isDirectory: true)
        folder = scratch.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: FolderFans.poolDirectory(of: folder))
        try? FileManager.default.removeItem(at: scratch)
    }

    /// A small coloured JPEG standing in for a cover.
    private func cover(_ name: String, red: CGFloat) throws -> URL {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 200, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(red: red, green: 0.3, blue: 0.6, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
        let url = scratch.appendingPathComponent(name + ".jpg")
        let out = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, try XCTUnwrap(bitmap.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        return url
    }

    private func waitForPool(_ count: Int) {
        let deadline = Date().addingTimeInterval(5)
        while FolderFans.poolCount(of: folder) < count, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func testCoversSeenAreKeptSmallAndDrawnFromLater() throws {
        let books = try (0..<5).map { (title: "Book \($0)", image: try cover("c\($0)", red: CGFloat($0) / 5), isPDF: false) }
        FolderFans.noteSeen(in: folder, covers: books)
        waitForPool(5)
        XCTAssertEqual(FolderFans.poolCount(of: folder), 5)

        let picks = FolderFans.poolPicks(3, in: folder, titles: [], avoiding: [])
        XCTAssertEqual(picks.count, 3)
        XCTAssertEqual(Set(picks.map(\.title)).count, 3, "one cover per title")
        let size = try XCTUnwrap(try picks[0].file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertLessThan(size, 20_000, "a small copy, not the cover itself")

        // Yesterday's are left out while there are others.
        let next = FolderFans.poolPicks(2, in: folder, titles: [], avoiding: Set(picks.map(\.key)))
        XCTAssertTrue(Set(next.map(\.key)).isDisjoint(with: picks.map(\.key)))
        // A title already in the fan is not drawn again.
        let without = FolderFans.poolPicks(5, in: folder, titles: [picks[0].title], avoiding: [])
        XCTAssertFalse(without.contains { $0.title == picks[0].title })
    }

    func testAFolderNeverSeenHasNoPool() {
        XCTAssertEqual(FolderFans.poolCount(of: folder), 0)
        XCTAssertTrue(FolderFans.poolPicks(3, in: folder, titles: [], avoiding: []).isEmpty)
    }
}
