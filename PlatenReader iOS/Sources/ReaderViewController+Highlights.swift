import PlatenCore
import UIKit

// A book's highlights on iOS: what the session asks of the reader. The
// menu, the note sheet and the export are the same for books and PDFs
// (ReaderBaseViewController+Highlights.swift).
extension ReaderViewController {
    /// A tap on a highlight: its menu, where the page says it is.
    func sessionShowHighlight(_ highlight: BookRecord.Highlight, at rect: CGRect?) {
        showHighlightMenu(highlight, at: rect.map { webView.convert($0, to: view) })
    }

    func sessionEditNote(_ highlight: BookRecord.Highlight) { editNote(of: highlight) }

    func sessionExportHighlights(_ markdown: String, filename: String) { shareHighlights(markdown, filename: filename) }
}
