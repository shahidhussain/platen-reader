import XCTest
@testable import PlatenCore

/// Bookmarks, highlights and their removals (BookAnnotations.swift): the
/// changes the reader makes, and the merge of two devices' copies.
final class BookAnnotationsTests: XCTestCase {
    private typealias Annotations = BookRecord.Annotations
    private let start = Date(timeIntervalSince1970: 1_765_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func record() -> BookRecord { BookRecord(key: "k", uniqueIdentifier: nil, fingerprint: "f") }

    private func mark(_ cfi: String, _ fraction: Double, at seconds: TimeInterval = 0) -> BookRecord.Bookmark {
        BookRecord.Bookmark(cfi: cfi, created: at(seconds), snippet: cfi, fraction: fraction)
    }

    private func light(_ id: String, _ fraction: Double = 0, style: BookRecord.HighlightStyle = .yellow,
                       note: String? = nil, at seconds: TimeInterval = 0, modified: TimeInterval? = nil) -> BookRecord.Highlight {
        var highlight = BookRecord.Highlight(id: id, cfi: "cfi-" + id, style: style, text: id, note: note,
                                             created: at(seconds), fraction: fraction)
        highlight.modified = modified.map(at)
        return highlight
    }

    // MARK: - Changes

    func testBookmarksAreKeptInReadingOrderAndNotAddedTwice() {
        var record = record()
        XCTAssertTrue(record.add(mark("b", 0.5), now: at(1)))
        XCTAssertTrue(record.add(mark("a", 0.1), now: at(2)))
        XCTAssertFalse(record.add(mark("a", 0.1), now: at(3)))
        XCTAssertEqual(record.bookmarks.map(\.cfi), ["a", "b"])
    }

    func testRemovingIsRemembered() {
        var record = record()
        record.add(mark("a", 0.1), now: at(1))
        record.add(light("h"), now: at(1))
        record.removeBookmarks(now: at(5)) { $0.cfi == "a" }
        record.removeHighlight(id: "h", now: at(6))
        XCTAssertTrue(record.bookmarks.isEmpty)
        XCTAssertNil(record.highlights)
        XCTAssertEqual(record.deletionList, [
            .init(kind: .bookmark, id: "a", time: at(5)), .init(kind: .highlight, id: "h", time: at(6)),
        ])
        // Nothing to remove: nothing remembered.
        record.removeHighlight(id: "gone", now: at(7))
        XCTAssertEqual(record.deletionList.count, 2)
    }

    func testAddingAgainForgetsTheRemovalAndIsLater() {
        var record = record()
        record.add(mark("a", 0.1), now: at(1))
        record.removeBookmarks(now: at(1)) { _ in true } // within the same second
        XCTAssertEqual(record.deletionList.first?.time, at(2), "a removal is after what it removes")
        record.add(mark("a", 0.1), now: at(1))
        XCTAssertNil(record.deleted)
        XCTAssertEqual(record.bookmarks.first?.created, at(3), "and adding again is after the removal")
    }

    func testAChangeToAHighlightIsDated() {
        var record = record()
        record.add(light("h"), now: at(1.4))
        XCTAssertEqual(record.highlightList[0].created, at(1), "whole seconds")
        XCTAssertNil(record.highlightList[0].modified)
        record.updateHighlight(id: "h", now: at(9)) { $0.style = .yellow } // no change
        XCTAssertNil(record.highlightList[0].modified)
        record.updateHighlight(id: "h", now: at(9)) { $0.note = "a note" }
        XCTAssertEqual(record.highlightList[0].modified, at(9))
        // The same words highlighted again: the colour changes, nothing is added.
        var again = light("other", style: .pink)
        again.cfi = "cfi-h"
        XCTAssertEqual(record.add(again, now: at(20)).id, "h")
        XCTAssertEqual(record.highlightList.map(\.style), [.pink])
        XCTAssertEqual(record.highlightList[0].modified, at(20))
    }

    func testOlderFilesStillLoadAndNewFieldsAreLeftOutWhenEmpty() throws {
        let encoder = JSONEncoder()
        var record = record()
        record.add(mark("a", 0.1), now: at(1))
        let json = String(decoding: try encoder.encode(record), as: UTF8.self)
        XCTAssertFalse(json.contains("deleted"))
        XCTAssertFalse(json.contains("modified"))
        XCTAssertEqual(try JSONDecoder().decode(BookRecord.self, from: Data(json.utf8)), record)
    }

    // MARK: - The merge

    func testEverythingEitherDeviceHasIsKept() {
        let phone = Annotations(bookmarks: [mark("a", 0.1)], highlights: [light("h1", 0.6)])
        let mac = Annotations(bookmarks: [mark("b", 0.05)], highlights: [light("h2", 0.2)])
        let merged = phone.merged(with: mac, now: at(100))
        XCTAssertEqual(merged.bookmarks.map(\.cfi), ["b", "a"], "in reading order")
        XCTAssertEqual(merged.highlights.map(\.id), ["h2", "h1"])
        XCTAssertEqual(mac.merged(with: phone, now: at(100)), merged, "the same from either side")
        XCTAssertEqual(merged.merged(with: phone, now: at(100)), merged, "and settled")
    }

    func testTheLaterEditWins() {
        let phone = Annotations(highlights: [light("h", style: .green, note: "phone", modified: 50)])
        let mac = Annotations(highlights: [light("h", style: .blue, note: "mac", modified: 60)])
        XCTAssertEqual(phone.merged(with: mac, now: at(100)).highlights.map(\.note), ["mac"])
        XCTAssertEqual(mac.merged(with: phone, now: at(100)).highlights.map(\.style), [.blue])
    }

    func testEditsAtTheSameSecondSettleTheSameWayOnBothDevices() {
        let phone = Annotations(highlights: [light("h", style: .green, modified: 50)])
        let mac = Annotations(highlights: [light("h", style: .blue, modified: 50)])
        XCTAssertEqual(phone.merged(with: mac, now: at(100)), mac.merged(with: phone, now: at(100)))
    }

    func testARemovalOnOneDeviceRemovesItOnTheOther() {
        let phone = Annotations(deleted: [.init(kind: .highlight, id: "h", time: at(30)),
                                          .init(kind: .bookmark, id: "a", time: at(30))])
        let mac = Annotations(bookmarks: [mark("a", 0.1), mark("b", 0.2)], highlights: [light("h")])
        let merged = mac.merged(with: phone, now: at(100))
        XCTAssertEqual(merged.bookmarks.map(\.cfi), ["b"])
        XCTAssertTrue(merged.highlights.isEmpty)
        XCTAssertEqual(merged.deleted.count, 2, "still remembered, for a third device")
    }

    func testAnEditAfterARemovalBringsItBack() {
        let phone = Annotations(deleted: [.init(kind: .highlight, id: "h", time: at(30))])
        let mac = Annotations(highlights: [light("h", note: "written later", modified: 40)])
        let merged = phone.merged(with: mac, now: at(100))
        XCTAssertEqual(merged.highlights.map(\.note), ["written later"])
        XCTAssertTrue(merged.deleted.isEmpty)
    }

    func testABookmarkAddedAgainAfterARemovalStays() {
        let phone = Annotations(deleted: [.init(kind: .bookmark, id: "a", time: at(30))])
        let mac = Annotations(bookmarks: [mark("a", 0.1, at: 31)])
        XCTAssertEqual(phone.merged(with: mac, now: at(100)).bookmarks.map(\.cfi), ["a"])
    }

    func testOldRemovalsAreForgotten() {
        let old = Annotations(deleted: [.init(kind: .bookmark, id: "a", time: at(0)),
                                        .init(kind: .bookmark, id: "b", time: at(BookRecord.deletionLifetime))])
        let merged = old.merged(with: Annotations(), now: at(BookRecord.deletionLifetime + 10))
        XCTAssertEqual(merged.deleted.map(\.id), ["b"])
    }
}
