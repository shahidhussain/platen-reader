import XCTest

/// Where a pinch on a PDF page settles (PDFZoom): a zoom kept for the next
/// pages, or back to the fit.
final class PDFZoomTests: XCTestCase {
    /// Zooming in a little is kept, so it carries to the next page.
    func testZoomingInALittleIsKept() {
        XCTAssertEqual(PDFZoom.settled(1.2, from: 1), 1.2)
        XCTAssertEqual(PDFZoom.settled(1.3, from: 1), 1.3)
    }

    /// The reader's report (3 Dec 2026): zoomed in, then pinched back out
    /// to about the fit, stopping a little above it. That looked fitted but
    /// was kept, so the next page came up zoomed in.
    func testZoomingBackOutNearTheFitReturnsToTheFit() {
        XCTAssertEqual(PDFZoom.settled(1.2, from: 1.6), 1)
        XCTAssertEqual(PDFZoom.settled(1.3, from: 2.5), 1)
        XCTAssertEqual(PDFZoom.settled(1.05, from: 1.3), 1)
    }

    /// Zooming out from a large zoom to one still well above the fit is a
    /// zoom chosen to read by, so it is kept.
    func testZoomingOutToALargerZoomIsKept() {
        XCTAssertEqual(PDFZoom.settled(1.8, from: 3), 1.8)
    }

    /// A pinch that ends very near the fit, either way, is the fit.
    func testTinyZoomsAreTheFit() {
        XCTAssertEqual(PDFZoom.settled(1.1, from: 1), 1)
        XCTAssertEqual(PDFZoom.settled(0.8, from: 1.5), 1)
        XCTAssertEqual(PDFZoom.settled(1, from: 1), 1)
    }
}
