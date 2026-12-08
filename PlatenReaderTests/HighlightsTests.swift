import PlatenCore
import XCTest

/// Highlights and notes (Shared/Highlights.swift): decoding the page's
/// messages, adding to a book's record, and the Markdown export.
final class HighlightsTests: XCTestCase {
    private func message(_ type: String, _ body: [String: Any]) -> ReaderMessage? {
        ReaderMessage(["type": type, "body": body] as [String: Any])
    }

    func testAddHighlightMessage() {
        XCTAssertEqual(message("addHighlight", ["cfi": "epubcfi(/6/4!/4/2,/1:0,/1:5)", "text": "Reader", "chapter": "One",
                                                "page": "", "fraction": 0.25, "note": true]),
                       .addHighlight(.init(cfi: "epubcfi(/6/4!/4/2,/1:0,/1:5)", text: "Reader", chapter: "One",
                                           page: nil, fraction: 0.25, withNote: true)))
        // No place or no words: not a highlight.
        XCTAssertNil(message("addHighlight", ["cfi": "", "text": "Reader"]))
        XCTAssertNil(message("addHighlight", ["cfi": "epubcfi(/6/2)", "text": ""]))
    }

    func testShowHighlightMessage() {
        XCTAssertEqual(message("showHighlight", ["id": "a", "rect": ["x": 1, "y": 2, "width": 3, "height": 4]]),
                       .showHighlight(id: "a", rect: CGRect(x: 1, y: 2, width: 3, height: 4)))
        XCTAssertEqual(message("showHighlight", ["id": "a"]), .showHighlight(id: "a", rect: nil))
    }

    func testHighlightsKeepReadingOrderAndSameWordsChangeStyle() {
        var record = BookRecord(key: "k", uniqueIdentifier: nil, fingerprint: "f")
        let later = record.addHighlight(.init(cfi: "b", text: "later", fraction: 0.6), style: .yellow)
        _ = record.addHighlight(.init(cfi: "a", text: "earlier", fraction: 0.2), style: .green)
        XCTAssertEqual(record.highlightList.map(\.cfi), ["a", "b"])

        // The same words again: the existing highlight takes the new style.
        let again = record.addHighlight(.init(cfi: "b", text: "later", fraction: 0.6), style: .pink)
        XCTAssertEqual(again.id, later.id)
        XCTAssertEqual(record.highlightList.count, 2)
        XCTAssertEqual(record.highlightList[1].style, .pink)

        record.updateHighlight(id: later.id) { $0.note = "Mine" }
        XCTAssertEqual(record.highlightList[1].note, "Mine")
    }

    func testMarkdownExport() {
        let highlights: [BookRecord.Highlight] = [
            .init(cfi: "a", style: .yellow, text: "It was a dark night.", chapter: "One", page: "3"),
            .init(cfi: "b", style: .blue, text: "Two lines\nof verse", note: "Lovely.\nRead again.", chapter: "One"),
            .init(cfi: "c", style: .underline, text: "The end.", chapter: "Two"),
        ]
        let markdown = HighlightExport.markdown(title: "A Book", author: "An Author", highlights: highlights)
        XCTAssertEqual(markdown, """
            # A Book

            An Author

            ## One

            > It was a dark night.
            >
            > — p. 3

            > Two lines
            > of verse

            Lovely.
            Read again.

            ## Two

            > The end.

            """)
    }

    func testExportFilenameIsSafe() {
        XCTAssertEqual(HighlightExport.filename(title: "Either/Or: A Fragment"), "Either-Or- A Fragment – Highlights.md")
    }
}
