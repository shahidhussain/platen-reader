import XCTest

/// What Home shows for folders and books while they are checked. iCloud
/// Drive and the device's own storage need no connection to answer, so they
/// are never held up by a network share that is out of reach, and never
/// greyed because the system was slow (reported 1 Jan 2027).
final class ReachTests: XCTestCase {
    func testWhichStorageAnswersWithoutAConnection() {
        XCTAssertTrue(StorageKind.device.answersLocally)
        XCTAssertTrue(StorageKind.iCloud.answersLocally)
        for kind in [StorageKind.network, .drive, .otherCloud] { XCTAssertFalse(kind.answersLocally, kind.rawValue) }
    }

    @MainActor
    func testNoAnswerGreysAShareButNotICloud() {
        XCTAssertEqual(Reach.after(.noAnswer, storage: .iCloud, before: .available), .available)
        XCTAssertEqual(Reach.after(.noAnswer, storage: .iCloud, before: .checking), .checking)
        XCTAssertEqual(Reach.after(.noAnswer, storage: .device, before: .inCloud), .inCloud)
        XCTAssertEqual(Reach.after(.noAnswer, storage: .network, before: .available), .unavailable)
        // A clear no greys either.
        XCTAssertEqual(Reach.after(.no, storage: .iCloud, before: .available), .unavailable)
        XCTAssertEqual(Reach.whileAsking(.iCloud), .checking)
        XCTAssertEqual(Reach.whileAsking(.network), .reconnecting)
    }

    /// Checks of a share that never answers fill their queue; one of an
    /// iCloud folder still runs.
    func testStuckSharesDoNotHoldUpICloud() {
        let stuck = DispatchSemaphore(value: 0)
        let shares = RecentList.checkQueue(for: .network)
        let count = shares.maxConcurrentOperationCount
        for _ in 0..<count { shares.addOperation { stuck.wait() } }
        defer { for _ in 0..<count { stuck.signal() } }
        let ran = expectation(description: "the iCloud check ran")
        RecentList.checkQueue(for: .iCloud).addOperation { ran.fulfill() }
        wait(for: [ran], timeout: 5)
    }
}
