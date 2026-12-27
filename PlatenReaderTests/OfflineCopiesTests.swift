import XCTest

/// Tests of `OfflineCopies` (Shared/OfflineCopies.swift): favourites kept
/// away from the device are copied to it, a copy goes when its book leaves
/// Favourites or the setting is turned off, and a changed original is
/// copied again. Books here are files in a temporary folder, standing in
/// for ones on a share or in iCloud (`needsCopy` says every book needs one).
@MainActor
final class OfflineCopiesTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private let suite = "org.platenreader.tests.offline"

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("OfflineCopiesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("share"), withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    private func make() -> (RecentList, OfflineCopies) {
        let list = RecentList(kind: .favorites, directory: root.appendingPathComponent("recents"), limit: 1000)
        let copies = OfflineCopies(list: list, directory: root.appendingPathComponent("offline"), defaults: defaults,
                                   needsCopy: { _ in true })
        return (list, copies)
    }

    private func book(_ name: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent("share").appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Waits (up to 5 s) for a condition the copies' background work makes
    /// true.
    private func waitFor(_ what: String, _ condition: @escaping () -> Bool) async {
        let start = Date()
        while !condition(), Date().timeIntervalSince(start) < 5 { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition(), what)
    }

    func testAFavouriteIsCopiedAndItsCopyGoesWhenItIsNoLongerOne() async throws {
        let (list, copies) = make()
        let original = try book("Middlemarch.epub", "the book")
        let item = try XCTUnwrap(list.opened(original))
        XCTAssertTrue(copies.isEnabled, "on unless turned off")
        copies.sync()
        await waitFor("copied") { copies.copyURL(for: item) != nil }
        let copy = try XCTUnwrap(copies.copyURL(for: item))
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "the book")
        XCTAssertEqual(copy.lastPathComponent, "Middlemarch.epub")
        XCTAssertTrue(OfflineCopies.isCopy(copy, in: copies.directory))
        XCTAssertFalse(OfflineCopies.isCopy(original, in: copies.directory))
        XCTAssertEqual(copies.copyURL(forBookAt: item.path), copy, "found from Recent Books by its path")
        XCTAssertGreaterThan(copies.bytes, 0)

        // Taken off Favourites: the copy is deleted.
        list.remove(item)
        copies.sync()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertNil(copies.copyURL(for: item))
        XCTAssertEqual(copies.bytes, 0)
    }

    func testTurningTheSettingOffDeletesEveryCopyAndOnCopiesAgain() async throws {
        let (list, copies) = make()
        let item = try XCTUnwrap(list.opened(try book("a.epub", "a")))
        copies.sync()
        await waitFor("copied") { copies.copyURL(for: item) != nil }
        copies.isEnabled = false
        XCTAssertNil(copies.copyURL(for: item))
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: copies.directory.path))?.count ?? 0, 0)
        copies.isEnabled = true
        await waitFor("copied again") { copies.copyURL(for: item) != nil }
    }

    func testAChangedOriginalIsCopiedAgain() async throws {
        let (list, copies) = make()
        let original = try book("b.epub", "first")
        let item = try XCTUnwrap(list.opened(original))
        copies.sync()
        await waitFor("copied") { copies.copyURL(for: item) != nil }
        try Data("second, longer".utf8).write(to: original)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: original.path)
        copies.sync()
        await waitFor("copied again") {
            copies.copyURL(for: item).flatMap { try? String(contentsOf: $0, encoding: .utf8) } == "second, longer"
        }
    }

    /// A book on the device itself needs no copy.
    func testBooksOnTheDeviceAreNotCopied() throws {
        let local = RecentItem(bookmark: Data(), name: "x.epub",
                               path: "/var/mobile/Containers/Data/Application/ID/Documents/x.epub", lastOpened: Date())
        XCTAssertFalse(OfflineCopies.isKeptElsewhere(local))
        let share = RecentItem(bookmark: Data(), name: "x.epub",
                               path: "/private/var/mobile/Library/LiveFiles/com.apple.filesystems.smbclientd/abc/books/x.epub",
                               lastOpened: Date())
        XCTAssertTrue(OfflineCopies.isKeptElsewhere(share))
        let cloud = RecentItem(bookmark: Data(), name: "x.epub",
                               path: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Books/x.epub",
                               lastOpened: Date())
        XCTAssertTrue(OfflineCopies.isKeptElsewhere(cloud))
    }

    // MARK: - Books kept by choice, favourites or not

    private func makeWithKept() -> (favourites: RecentList, kept: RecentList, copies: OfflineCopies) {
        let recents = root.appendingPathComponent("recents")
        let favourites = RecentList(kind: .favorites, directory: recents, limit: 1000)
        let kept = RecentList(kind: .kept, directory: recents, limit: 1000)
        let copies = OfflineCopies(list: favourites, kept: kept, directory: root.appendingPathComponent("offline"),
                                   defaults: defaults, needsCopy: { _ in true })
        return (favourites, kept, copies)
    }

    /// A kept book is copied even with Keep Favourites off, found by its
    /// path, and its copy goes when it is no longer kept.
    func testAKeptBookIsCopiedWhateverTheFavouritesSetting() async throws {
        let (_, kept, copies) = makeWithKept()
        copies.isEnabled = false
        let original = try book("Emma.epub", "emma")
        let item = try XCTUnwrap(kept.opened(original))
        copies.sync()
        await waitFor("copied") { copies.copyURL(forBookAt: item.path) != nil }
        let copy = try XCTUnwrap(copies.copyURL(forBookAt: item.path))
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "emma")

        kept.remove(item)
        copies.sync()
        XCTAssertNil(copies.copyURL(forBookAt: item.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    /// A book that is both kept and a favourite has one copy (the kept
    /// one), which stays when it stops being a favourite.
    func testAKeptFavouriteHasOneCopy() async throws {
        let (favourites, kept, copies) = makeWithKept()
        let original = try book("Persuasion.epub", "persuasion")
        let keptItem = try XCTUnwrap(kept.opened(original))
        let favourite = try XCTUnwrap(favourites.opened(original))
        copies.sync()
        await waitFor("copied") { copies.copyURL(for: favourite) != nil }
        XCTAssertEqual(copies.copied, [keptItem.id], "one copy, the kept one")
        XCTAssertEqual(copies.copyURL(for: favourite), copies.copyURL(for: keptItem))

        favourites.remove(favourite)
        copies.sync()
        XCTAssertNotNil(copies.copyURL(forBookAt: keptItem.path), "still kept")
    }

    /// Recent Books' On This Device filter: a book stored on the device
    /// counts, one kept elsewhere only once its copy is made.
    func testWhatCanBeReadOffline() async throws {
        let recents = root.appendingPathComponent("recents")
        let favourites = RecentList(kind: .favorites, directory: recents, limit: 1000)
        let kept = RecentList(kind: .kept, directory: recents, limit: 1000)
        let books = RecentList(kind: .books, directory: recents, limit: 1000)
        // Books in "share" stand for ones kept elsewhere; "here" is the device.
        let copies = OfflineCopies(list: favourites, kept: kept, directory: root.appendingPathComponent("offline"),
                                   defaults: defaults, needsCopy: { $0.path.contains("/share/") })
        let here = root.appendingPathComponent("here.epub")
        try Data("here".utf8).write(to: here)
        let local = try XCTUnwrap(books.opened(here))
        XCTAssertTrue(copies.canBeReadOffline(local), "stored on the device")

        let away = try book("Away.epub", "away")
        let recent = try XCTUnwrap(books.opened(away))
        XCTAssertFalse(copies.canBeReadOffline(recent), "kept elsewhere, with no copy")
        _ = try XCTUnwrap(kept.opened(away))
        copies.sync()
        await waitFor("copied") { copies.canBeReadOffline(recent) }
    }

    /// Recent Books does not drop a kept book for age.
    func testRecentBooksHoldsOnToKeptBooks() throws {
        let recents = root.appendingPathComponent("recents")
        let books = RecentList(kind: .books, directory: recents, limit: 2)
        let kept = RecentList(kind: .kept, directory: recents, limit: 1000)
        books.neverDropped = { kept.contains(RecentItem.pathURL($0.path)) }
        let first = try book("First.epub", "1")
        XCTAssertNotNil(kept.opened(first))
        XCTAssertNotNil(books.opened(first, now: Date(timeIntervalSinceReferenceDate: 1)))
        for (i, name) in ["Second.epub", "Third.epub", "Fourth.epub"].enumerated() {
            XCTAssertNotNil(books.opened(try book(name, name), now: Date(timeIntervalSinceReferenceDate: Double(10 + i))))
        }
        XCTAssertEqual(books.items.map(\.name), ["Fourth.epub", "First.epub"], "the kept book stays; the oldest other goes")
    }
}
