import AppKit
import PlatenCore

// A book's highlights on the Mac: what the session asks of the reader. The
// menu, the note sheet and the export are the same for books and PDFs
// (ReaderBaseViewController+Highlights.swift).
extension ReaderViewController {
    /// A click on a highlight: its menu, hung just below the words clicked
    /// (the web view is flipped: y grows downwards), or in the middle if
    /// the page could not say where they are.
    func sessionShowHighlight(_ highlight: BookRecord.Highlight, at rect: CGRect?) {
        let place = rect.map { NSPoint(x: $0.minX, y: $0.maxY + 4) }
            ?? NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
        highlightMenu(for: highlight).popUp(positioning: nil, at: place, in: webView)
    }

    func sessionEditNote(_ highlight: BookRecord.Highlight) { editNote(of: highlight) }

    func sessionExportHighlights(_ markdown: String, filename: String) { saveHighlights(markdown, filename: filename) }
}
