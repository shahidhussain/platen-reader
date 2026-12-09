import XCTest

/// Tests of `PositionSync` (Shared/PositionSync.swift), the reading position
/// shared between devices through iCloud key-value storage. iCloud itself is
/// never touched: a stand-in store keeps the entries in a dictionary.
final class PositionSyncTests: XCTestCase {
    /// iCloud key-value storage, as a dictionary.
    final class FakeStore: CloudKeyValueStore {
        var values: [String: Data] = [:]
        var reads = 0
        var writes = 0
        func data(forKey key: String) -> Data? { reads += 1; return values[key] }
        func set(_ data: Data?, forKey key: String) { writes += 1; values[key] = data }
        var allKeys: [String] { Array(values.keys) }
        func synchronize() {}
    }

    private var defaults: UserDefaults!
    private let suite = "org.platenreader.tests.positionsync"
    private var clock = Date(timeIntervalSince1970: 1_765_000_000)

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        PositionSync.deviceName = "Test Mac"
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func make(_ store: FakeStore, limit: Int = PositionSync.defaultLimit) -> PositionSync {
        PositionSync(store: store, defaults: defaults, limit: limit, now: { [unowned self] in self.clock })
    }

    private func cloud(_ position: String, fraction: Double, at time: Date, from installation: String = "other") -> CloudPosition {
        CloudPosition(position: position, fraction: fraction, time: time, device: "iPhone", installation: installation)
    }

    // MARK: - Newest wins, and asking versus jumping

    func testNoCloudEntryStays() {
        XCTAssertEqual(PositionSync.decide(local: nil, cloud: nil, installation: "me"), .stay)
    }

    func testFirstOpenOnThisDeviceJumpsWithoutAsking() {
        let entry = cloud("epubcfi(/6/8!/4/2)", fraction: 0.62, at: clock)
        XCTAssertEqual(PositionSync.decide(local: nil, cloud: entry, installation: "me"), .jump(entry))
    }

    func testNewerAndElsewhereIsOffered() {
        let local = LocalPosition(position: "epubcfi(/6/4!/4/2)", fraction: 0.10, time: clock)
        let entry = cloud("epubcfi(/6/8!/4/2)", fraction: 0.62, at: clock.addingTimeInterval(60))
        XCTAssertEqual(PositionSync.decide(local: local, cloud: entry, installation: "me"), .offer(entry))
    }

    func testOlderCloudEntryLosesToThisDevice() {
        let local = LocalPosition(position: "epubcfi(/6/4!/4/2)", fraction: 0.10, time: clock)
        let entry = cloud("epubcfi(/6/8!/4/2)", fraction: 0.62, at: clock.addingTimeInterval(-60))
        XCTAssertEqual(PositionSync.decide(local: local, cloud: entry, installation: "me"), .stay)
    }

    func testNewerButNearlyTheSamePlaceIsNotAskedAbout() {
        let local = LocalPosition(position: "epubcfi(/6/8!/4/2/1:0)", fraction: 0.620, time: clock)
        let entry = cloud("epubcfi(/6/8!/4/2/3:10)", fraction: 0.622, at: clock.addingTimeInterval(60))
        XCTAssertEqual(PositionSync.decide(local: local, cloud: entry, installation: "me"), .stay)
    }

    func testPDFsCompareByPage() {
        let local = LocalPosition(position: "page:40", fraction: 0.400, time: clock)
        let nextPage = cloud("page:41", fraction: 0.404, at: clock.addingTimeInterval(60))
        XCTAssertEqual(PositionSync.decide(local: local, cloud: nextPage, installation: "me"), .offer(nextPage))
        let samePage = cloud("page:40", fraction: 0.400, at: clock.addingTimeInterval(60))
        XCTAssertEqual(PositionSync.decide(local: local, cloud: samePage, installation: "me"), .stay)
    }

    func testOwnEntryIsNeverOfferedBack() {
        let local = LocalPosition(position: "page:1", fraction: 0.01, time: clock)
        let mine = cloud("page:90", fraction: 0.9, at: clock.addingTimeInterval(60), from: "me")
        XCTAssertEqual(PositionSync.decide(local: local, cloud: mine, installation: "me"), .stay)
    }

    // MARK: - Writing, and its timing

    func testNoteWritesThenWaitsThirtySecondsThenFlushWrites() throws {
        let store = FakeStore()
        let sync = make(store)
        sync.note(key: "abc", position: "page:3", fraction: 0.3)
        XCTAssertEqual(store.writes, 1, "the first place is written at once")
        XCTAssertEqual(sync.cloudPosition(forKey: "abc")?.position, "page:3")
        XCTAssertEqual(sync.cloudPosition(forKey: "abc")?.device, "Test Mac")

        clock.addTimeInterval(5)
        sync.note(key: "abc", position: "page:4", fraction: 0.4)
        XCTAssertEqual(store.writes, 1, "within 30 seconds, it waits")
        sync.flush(key: "abc")
        XCTAssertEqual(store.writes, 2, "closing the book writes what was waiting")
        XCTAssertEqual(sync.cloudPosition(forKey: "abc")?.position, "page:4")

        clock.addTimeInterval(31)
        sync.note(key: "abc", position: "page:5", fraction: 0.5)
        XCTAssertEqual(store.writes, 3, "after 30 seconds it is written again")
    }

    func testEntriesStaySmall() throws {
        let store = FakeStore()
        PositionSync.deviceName = "Shahid’s MacBook Pro"
        make(store).note(key: "6999b1b98200e4b6899381de21a9a27e", position: "epubcfi(/6/14!/4/2[chapter-3]/10/1:364)",
                         fraction: 0.6234567)
        let data = try XCTUnwrap(store.values["pos.6999b1b98200e4b6899381de21a9a27e"])
        XCTAssertLessThan(data.count, 160, String(decoding: data, as: UTF8.self))
    }

    // MARK: - Keeping within Apple's limits

    func testOldestBooksAreRemovedAtTheCap() {
        let store = FakeStore()
        let sync = make(store, limit: 3)
        for (n, key) in ["a", "b", "c", "d", "e"].enumerated() {
            clock.addTimeInterval(Double(n + 1) * 100)
            sync.note(key: key, position: "page:\(n)", fraction: 0)
        }
        XCTAssertEqual(Set(store.values.keys), ["pos.c", "pos.d", "pos.e"])
    }

    func testOtherKeysAreLeftAlone() {
        let store = FakeStore()
        store.values["something.else"] = Data("x".utf8)
        let sync = make(store, limit: 1)
        sync.note(key: "a", position: "page:1", fraction: 0)
        clock.addTimeInterval(100)
        sync.note(key: "b", position: "page:1", fraction: 0)
        XCTAssertEqual(Set(store.values.keys), ["something.else", "pos.b"])
        sync.clear()
        XCTAssertEqual(Set(store.values.keys), ["something.else"])
    }

    // MARK: - The setting, and Clear

    func testOffMeansNothingIsReadOrWritten() {
        let store = FakeStore()
        store.values["pos.abc"] = try? JSONEncoder().encode(cloud("page:9", fraction: 0.9, at: clock))
        let sync = make(store)
        XCTAssertTrue(sync.isEnabled, "on unless turned off")
        sync.isEnabled = false
        store.reads = 0
        sync.refresh()
        sync.note(key: "xyz", position: "page:1", fraction: 0.1)
        sync.flushAll()
        XCTAssertNil(sync.cloudPosition(forKey: "abc"))
        XCTAssertEqual(store.reads, 0)
        XCTAssertEqual(store.writes, 0)
    }

    func testTurningOffDropsWhatWasWaiting() {
        let store = FakeStore()
        let sync = make(store)
        sync.note(key: "abc", position: "page:1", fraction: 0.1)
        sync.note(key: "abc", position: "page:2", fraction: 0.2) // waiting
        sync.isEnabled = false
        sync.isEnabled = true
        sync.flushAll()
        XCTAssertEqual(sync.cloudPosition(forKey: "abc")?.position, "page:1")
    }

    func testClearRemovesEveryEntry() {
        let store = FakeStore()
        let sync = make(store)
        sync.note(key: "a", position: "page:1", fraction: 0.1)
        sync.note(key: "b", position: "page:2", fraction: 0.2)
        sync.clear()
        XCTAssertTrue(store.values.isEmpty)
    }

    func testInstallationIsKept() {
        let first = make(FakeStore()).installation
        XCTAssertEqual(first.count, 8)
        XCTAssertEqual(make(FakeStore()).installation, first)
    }
}
