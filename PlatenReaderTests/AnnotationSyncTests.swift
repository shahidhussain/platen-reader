import PlatenCore
import XCTest

/// Tests of `AnnotationSync` (Shared/AnnotationSync.swift): bookmarks,
/// highlights and notes shared between devices through iCloud key-value
/// storage. iCloud itself is never touched: two "devices" share a stand-in
/// store. (The merge's own rules are tested in PlatenCore.)
final class AnnotationSyncTests: XCTestCase {
    private typealias FakeStore = PositionSyncTests.FakeStore

    private let suite = "org.platenreader.tests.annotationsync"
    private var defaults: UserDefaults!
    private var clock = Date(timeIntervalSince1970: 1_765_000_000)

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// One device's syncing, over the shared store.
    private func device(_ store: FakeStore, budget: Int = AnnotationSync.defaultBudget) -> (AnnotationSync, CloudSync) {
        let cloud = CloudSync(store: store, defaults: defaults)
        return (AnnotationSync(sync: cloud, budget: budget, now: { [unowned self] in self.clock }), cloud)
    }

    private func record(_ key: String = "book") -> BookRecord {
        BookRecord(key: key, uniqueIdentifier: nil, fingerprint: "f")
    }

    private func highlight(_ id: String, text: String = "some words") -> BookRecord.Highlight {
        BookRecord.Highlight(id: id, cfi: "cfi-" + id, style: .yellow, text: text, fraction: 0.5)
    }

    // MARK: - From one device to another

    func testWhatIsMadeOnOneDeviceArrivesOnTheOther() {
        let store = FakeStore()
        let (phone, _) = device(store), (mac, _) = device(store)

        var onPhone = record()
        onPhone.add(highlight("h"), now: clock)
        onPhone.add(BookRecord.Bookmark(cfi: "page:3", snippet: "A page", fraction: 0.3), now: clock)
        XCTAssertFalse(phone.reconcile(&onPhone), "nothing new for the phone itself")
        XCTAssertNotNil(store.values["ann.book"])

        var onMac = record()
        XCTAssertTrue(mac.reconcile(&onMac))
        XCTAssertEqual(onMac.annotations, onPhone.annotations)
        let writes = store.writes
        XCTAssertFalse(mac.reconcile(&onMac), "in step now")
        XCTAssertEqual(store.writes, writes, "and nothing more to write")
    }

    func testBothDevicesKeepEachOthers() {
        let store = FakeStore()
        let (phone, _) = device(store), (mac, _) = device(store)
        var onPhone = record(), onMac = record()
        onPhone.add(highlight("p"), now: clock)
        onMac.add(highlight("m"), now: clock)
        phone.reconcile(&onPhone)
        XCTAssertTrue(mac.reconcile(&onMac))
        clock.addTimeInterval(60)
        XCTAssertTrue(phone.reconcile(&onPhone))
        XCTAssertEqual(Set(onPhone.highlightList.map(\.id)), ["p", "m"])
        XCTAssertEqual(onPhone.annotations, onMac.annotations)
    }

    func testARemovalAndAnEditCross() {
        let store = FakeStore()
        let (phone, _) = device(store), (mac, _) = device(store)
        var onPhone = record()
        onPhone.add(highlight("gone"), now: clock)
        onPhone.add(highlight("kept"), now: clock)
        phone.reconcile(&onPhone)
        var onMac = record()
        mac.reconcile(&onMac)

        clock.addTimeInterval(60)
        onMac.removeHighlight(id: "gone", now: clock)
        onMac.updateHighlight(id: "kept", now: clock) { $0.note = "from the Mac" }
        mac.reconcile(&onMac)

        XCTAssertTrue(phone.reconcile(&onPhone))
        XCTAssertEqual(onPhone.highlightList.map(\.id), ["kept"])
        XCTAssertEqual(onPhone.highlightList.first?.note, "from the Mac")
    }

    // MARK: - Writing

    func testASecondChangeSoonAfterWaitsForTheFlush() {
        let store = FakeStore()
        let (sync, _) = device(store)
        var book = record()
        book.add(highlight("a"), now: clock)
        sync.reconcile(&book)
        XCTAssertEqual(store.writes, 1)
        clock.addTimeInterval(2)
        book.add(highlight("b"), now: clock)
        sync.reconcile(&book)
        XCTAssertEqual(store.writes, 1, "too soon to write again")
        XCTAssertFalse(sync.reconcile(&book), "what is waiting counts as shared")
        sync.flush(key: "book") // the book closes
        XCTAssertEqual(store.writes, 2)
        var other = record()
        device(store).0.reconcile(&other)
        XCTAssertEqual(other.highlightList.map(\.id).sorted(), ["a", "b"])
    }

    func testEntriesAreCompressed() throws {
        let store = FakeStore()
        let (sync, _) = device(store)
        var book = record()
        let passage = String(repeating: "It was the best of times, it was the worst of times. ", count: 4)
        for n in 0..<40 { book.add(highlight("h\(n)", text: passage), now: clock) }
        sync.reconcile(&book)
        let size = try XCTUnwrap(store.values["ann.book"]).count
        XCTAssertLessThan(size, 40 * passage.utf8.count / 3, "\(size) bytes")
    }

    func testAnEntryThatCannotBeReadIsLeftOutOfTheMerge() {
        let store = FakeStore()
        store.values["ann.book"] = Data("not ours".utf8)
        let (sync, _) = device(store)
        var book = record()
        book.add(highlight("a"), now: clock)
        XCTAssertFalse(sync.reconcile(&book))
        XCTAssertEqual(book.highlightList.map(\.id), ["a"])
    }

    // MARK: - Keeping within Apple's limits

    func testTheBooksChangedLongestAgoStopBeingSharedWhenRoomIsShort() {
        let store = FakeStore()
        let (sync, _) = device(store, budget: 700)
        var books: [BookRecord] = []
        for name in ["a", "b", "c", "d"] {
            clock.addTimeInterval(100)
            var book = record(name)
            // Words that do not compress away, so each entry has some size.
            book.add(highlight(name, text: (0..<12).map { _ in UUID().uuidString }.joined()), now: clock)
            sync.reconcile(&book)
            books.append(book)
        }
        let kept = Set(store.values.keys)
        XCTAssertTrue(kept.contains("ann.d"), "the one just written always stays")
        XCTAssertFalse(kept.contains("ann.a"), "the oldest went first")
        XCTAssertLessThan(kept.count, 4)

        // Nothing was lost on the device, and the book is shared again when
        // it next changes.
        var first = books[0]
        XCTAssertFalse(sync.reconcile(&first))
        XCTAssertEqual(first.highlightList.count, 1)
        XCTAssertNotNil(store.values["ann.a"])
    }

    // MARK: - The setting, Clear, and news from other devices

    func testOffNothingIsReadOrWritten() {
        let store = FakeStore()
        let (phone, _) = device(store)
        var shared = record()
        shared.add(highlight("h"), now: clock)
        phone.reconcile(&shared)

        let (sync, cloud) = device(store)
        cloud.isEnabled = false
        let reads = store.reads, writes = store.writes
        var book = record()
        book.add(highlight("mine"), now: clock)
        XCTAssertFalse(sync.reconcile(&book))
        sync.flush(key: "book")
        XCTAssertEqual(book.highlightList.map(\.id), ["mine"])
        XCTAssertEqual(store.reads, reads)
        XCTAssertEqual(store.writes, writes)
    }

    func testClearRemovesOnlyTheAnnotations() {
        let store = FakeStore()
        store.values["pos.book"] = Data("place".utf8)
        let (sync, _) = device(store)
        var book = record()
        book.add(highlight("h"), now: clock)
        sync.reconcile(&book)
        sync.clear()
        XCTAssertEqual(Set(store.values.keys), ["pos.book"])
    }

    func testAnotherDevicesChangeIsAnnouncedForItsBook() {
        let (sync, cloud) = device(FakeStore())
        let told = expectation(forNotification: AnnotationSync.didChangeNotification, object: sync) { note in
            (note.userInfo?["keys"] as? [String]) == ["book"]
        }
        cloud.externalChange(["pos.other", "ann.book"])
        wait(for: [told], timeout: 1)
    }
}
