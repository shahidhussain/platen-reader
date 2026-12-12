import CoreText
import PDFKit
import PlatenCore
import XCTest

/// Highlights in PDFs (Shared/PDFHighlights.swift): where one is kept, its
/// words, and its drawing on the pages.
final class PDFHighlightsTests: XCTestCase {
    /// A one-page PDF with a line of real text, drawn here so the test needs
    /// no fixture (the generated corpus is not there when CI runs these).
    private func fixture() throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 200)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        let text = NSAttributedString(string: "The quick brown fox jumps over the lazy dog.",
                                      attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        context.textPosition = CGPoint(x: 40, y: 120)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        context.endPDFPage()
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    func testThePlaceIsKeptAsTextAndReadBack() throws {
        let place = try XCTUnwrap(PDFHighlightPlace(runs: [.init(page: 12, start: 340, length: 25), .init(page: 13, start: 0, length: 18)]))
        XCTAssertEqual(place.text, "page:12|12:340+25,13:0+18")
        XCTAssertEqual(PDFHighlightPlace(place.text), place)
        XCTAssertEqual(place.firstPage, 12)
        // Not a PDF highlight: a bookmark's page, a book's CFI, nonsense.
        XCTAssertNil(PDFHighlightPlace("page:12"))
        XCTAssertNil(PDFHighlightPlace("epubcfi(/6/4!/4/2,/1:0,/1:5)"))
        XCTAssertNil(PDFHighlightPlace("page:1|1:x+2"))
        XCTAssertNil(PDFHighlightPlace(runs: [.init(page: 0, start: 0, length: 0)]))
    }

    func testReadingOrder() throws {
        let early = try XCTUnwrap(PDFHighlightPlace(runs: [.init(page: 2, start: 500, length: 5)]))
        let later = try XCTUnwrap(PDFHighlightPlace(runs: [.init(page: 2, start: 900, length: 5)]))
        let next = try XCTUnwrap(PDFHighlightPlace(runs: [.init(page: 3, start: 0, length: 5)]))
        XCTAssertLessThan(early.fraction(pageCount: 10), later.fraction(pageCount: 10))
        XCTAssertLessThan(later.fraction(pageCount: 10), next.fraction(pageCount: 10))
    }

    func testAPassageReadsAsOneLine() {
        XCTAssertEqual(PDFHighlightText.passage("It was the best\nof times, it was the worst of\n  times."),
                       "It was the best of times, it was the worst of times.")
        XCTAssertEqual(PDFHighlightText.passage("an extra-\nordinary  thing"), "an extraordinary thing", "a word split at a line end")
        XCTAssertEqual(PDFHighlightText.passage("pages 12-\n14"), "pages 12- 14", "not a split word")
    }

    /// A selection on a page becomes a place, and the place draws the same
    /// words back on the page, found again by a point on them.
    func testASelectionIsDrawnWhereItWasMade() throws {
        let document = try fixture()
        let page = try XCTUnwrap(document.page(at: 0))
        let text = try XCTUnwrap(page.string)
        try XCTSkipIf(text.count < 12, "the fixture's first page has too little text")
        let selection = try XCTUnwrap(page.selection(for: NSRange(location: 2, length: 8)))
        let place = try XCTUnwrap(PDFHighlightPlace(selection: selection, in: document))
        XCTAssertEqual(place.runs, [.init(page: 0, start: 2, length: 8)])

        let highlight = BookRecord.Highlight(id: "one", cfi: place.text, style: .yellow, text: "words")
        let layer = PDFHighlightLayer()
        var painted: [BookRecord.HighlightStyle] = []
        let before = page.annotations.count
        layer.draw([highlight], in: document) { _, style in painted.append(style) }
        XCTAssertGreaterThan(page.annotations.count, before)
        XCTAssertEqual(Set(painted), [.yellow])

        let line = try XCTUnwrap(layer.firstLine(of: "one"))
        XCTAssertTrue(line.page === page)
        XCTAssertEqual(layer.highlightID(at: CGPoint(x: line.bounds.midX, y: line.bounds.midY), on: page), "one")
        XCTAssertNil(layer.highlightID(at: CGPoint(x: -50, y: -50), on: page))
        XCTAssertTrue(page.annotations.contains { layer.owns($0) })

        // Drawn again with none: the page is as it was.
        layer.draw([], in: document) { _, _ in }
        XCTAssertEqual(page.annotations.count, before)
        XCTAssertNil(layer.firstLine(of: "one"))
    }

    func testAHighlightsPlaceIsItsFirstPageToJumpTo() throws {
        // (`PDFReaderModel.pageIndex(for:)` reads the page before the bar.)
        let place = try XCTUnwrap(PDFHighlightPlace(runs: [.init(page: 7, start: 1, length: 2)]))
        XCTAssertEqual(Int(place.text.dropFirst(5).prefix(while: \.isNumber)), 7)
    }
}
