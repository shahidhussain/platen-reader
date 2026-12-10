import Foundation
import PDFKit
import PlatenCore

// Highlights and notes in PDFs (9 Dec 2026; books have had them since 8 Dec:
// Shared/Highlights.swift). The same record, the same four colours and
// underline, the same list, notes and Markdown export. Only the anchor and
// the drawing differ: a PDF highlight is runs of characters on pages
// (`PDFHighlightPlace`), drawn as highlight annotations on the pages in
// memory (`PDFHighlightLayer`). Platen never writes PDFs, so the file is
// never changed: the highlights live in the book's record, as a book's do.

/// Where a PDF highlight is: the characters marked on each page it touches
/// (a passage can run over a page break). Kept in the highlight's `cfi`
/// field as "page:12|12:340+25,13:0+18": the first page (so a jump to the
/// highlight is a jump to that page, as for a PDF's bookmarks), then each
/// run as page:start+length, counted in the page's own text.
struct PDFHighlightPlace: Equatable {
    struct Run: Equatable {
        var page: Int
        var start: Int
        var length: Int
        var range: NSRange { NSRange(location: start, length: length) }
    }

    var runs: [Run]

    init?(runs: [Run]) {
        let real = runs.filter { $0.page >= 0 && $0.start >= 0 && $0.length > 0 }
        guard !real.isEmpty else { return nil }
        self.runs = real
    }

    /// From the kept form; nil for anything else (a book's CFI, say).
    init?(_ text: String) {
        guard text.hasPrefix("page:"), let bar = text.firstIndex(of: "|") else { return nil }
        var runs: [Run] = []
        for part in text[text.index(after: bar)...].split(separator: ",") {
            let pageAndRest = part.split(separator: ":")
            guard pageAndRest.count == 2, let page = Int(pageAndRest[0]) else { return nil }
            let startAndLength = pageAndRest[1].split(separator: "+")
            guard startAndLength.count == 2, let start = Int(startAndLength[0]), let length = Int(startAndLength[1]) else { return nil }
            runs.append(Run(page: page, start: start, length: length))
        }
        self.init(runs: runs)
    }

    /// The selection's characters, page by page. Nil if it holds no text.
    init?(selection: PDFSelection, in document: PDFDocument) {
        var runs: [Run] = []
        for page in selection.pages {
            let index = document.index(for: page)
            guard index != NSNotFound else { continue }
            for n in 0..<selection.numberOfTextRanges(on: page) {
                let range = selection.range(at: n, on: page)
                guard range.location != NSNotFound, range.length > 0 else { continue }
                // Touching runs on a page are one run.
                if let last = runs.last, last.page == index, last.start + last.length >= range.location {
                    runs[runs.count - 1].length = max(last.length, range.location + range.length - last.start)
                } else {
                    runs.append(Run(page: index, start: range.location, length: range.length))
                }
            }
        }
        self.init(runs: runs.sorted { ($0.page, $0.start) < ($1.page, $1.start) })
    }

    var firstPage: Int { runs[0].page }

    /// The kept form.
    var text: String {
        "page:\(firstPage)|" + runs.map { "\($0.page):\($0.start)+\($0.length)" }.joined(separator: ",")
    }

    /// Where it comes in the document (0–1), to keep the list in reading
    /// order: by page, then by how far down the page's text it begins.
    func fraction(pageCount: Int) -> Double {
        let within = min(Double(runs[0].start) / 1_000_000, 0.999)
        return (Double(firstPage) + within) / Double(max(pageCount, 1))
    }
}

/// A selection's words as one passage: PDFKit gives each line of the page
/// on a line of its own, so the breaks become spaces, and a word hyphenated
/// across a line end is joined again.
enum PDFHighlightText {
    static func passage(_ text: String) -> String {
        var out = ""
        for line in text.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if out.hasSuffix("-"), out.dropLast().last?.isLetter == true, line.first?.isLowercase == true {
                out.removeLast()
            } else if !out.isEmpty {
                out += " "
            }
            out += line
        }
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// What the PDF reader on screen does for highlights that is its platform's
/// own (each app's `PDFReaderViewController`).
protocol PDFHighlightHost: AnyObject {
    /// What is selected on the page now, if anything.
    var highlightSelection: PDFSelection? { get }
    /// The selection has been highlighted: it goes.
    func highlightClearSelection()
    /// Gives a highlight's annotation its colour (the platform's colour
    /// type; shared code has neither AppKit nor UIKit).
    func highlightPaint(_ annotation: PDFAnnotation, style: BookRecord.HighlightStyle)
    /// Opens the note editor for a highlight.
    func highlightEditNote(_ highlight: BookRecord.Highlight)
    /// Saves or shares the Markdown export.
    func highlightExport(_ markdown: String, filename: String)
    /// Says something to VoiceOver ("Highlighted").
    func highlightAnnounce(_ text: String)
}

/// The highlights as drawn on the pages: one annotation for each line of
/// each highlight, on the document in memory (never saved).
final class PDFHighlightLayer {
    private var drawn: [(id: String, page: PDFPage, annotation: PDFAnnotation)] = []

    /// Draws `highlights` in place of what was drawn before. `paint` gives
    /// each annotation its colour.
    func draw(_ highlights: [BookRecord.Highlight], in document: PDFDocument,
              paint: (PDFAnnotation, BookRecord.HighlightStyle) -> Void) {
        for mark in drawn { mark.page.removeAnnotation(mark.annotation) }
        drawn.removeAll()
        for highlight in highlights {
            guard let place = PDFHighlightPlace(highlight.cfi) else { continue }
            for run in place.runs {
                guard let page = document.page(at: run.page), let selection = page.selection(for: run.range) else { continue }
                for line in selection.selectionsByLine() {
                    let bounds = line.bounds(for: page)
                    guard bounds.width > 0, bounds.height > 0 else { continue }
                    let underline = highlight.style == .underline
                    let annotation = PDFAnnotation(bounds: bounds, forType: underline ? .underline : .highlight, withProperties: nil)
                    // The line's four corners, relative to the bounds (an
                    // underline runs along their bottom).
                    annotation.quadrilateralPoints = [
                        CGPoint(x: 0, y: bounds.height), CGPoint(x: bounds.width, y: bounds.height),
                        CGPoint(x: 0, y: 0), CGPoint(x: bounds.width, y: 0),
                    ].map { NSValue(pdfPoint: $0) }
                    if underline {
                        let border = PDFBorder()
                        border.lineWidth = 1.5
                        annotation.border = border
                    }
                    paint(annotation, highlight.style)
                    page.addAnnotation(annotation)
                    drawn.append((highlight.id, page, annotation))
                }
            }
        }
    }

    /// The highlight drawn at a point on a page (page coordinates), if any.
    func highlightID(at point: CGPoint, on page: PDFPage) -> String? {
        drawn.first { $0.page === page && $0.annotation.bounds.insetBy(dx: -2, dy: -2).contains(point) }?.id
    }

    /// Where a highlight begins: its first line's page and bounds.
    func firstLine(of id: String) -> (page: PDFPage, bounds: CGRect)? {
        drawn.first { $0.id == id }.map { ($0.page, $0.annotation.bounds) }
    }

    /// Whether an annotation is one of the highlights (not the PDF's own).
    func owns(_ annotation: PDFAnnotation) -> Bool {
        drawn.contains { $0.annotation === annotation }
    }
}

private extension NSValue {
    /// A point as PDFKit's annotations take it on each platform.
    convenience init(pdfPoint point: CGPoint) {
        #if os(macOS)
        self.init(point: point)
        #else
        self.init(cgPoint: point)
        #endif
    }
}

// MARK: - The commands (HighlightCommands), for both apps' PDF readers

extension PDFReaderModel: HighlightCommands {
    /// Highlights what is selected, in the colour last used; with a note,
    /// the note editor then opens for it. Selecting the very same words
    /// again changes that highlight's colour rather than adding another.
    func highlightSelection(withNote: Bool) {
        guard let selection = highlightHost?.highlightSelection,
              let place = PDFHighlightPlace(selection: selection, in: document) else { return }
        let words = PDFHighlightText.passage(selection.string ?? "")
        guard !words.isEmpty else { return }
        let draft = ReaderMessage.HighlightDraft(
            cfi: place.text, text: words, chapter: chapterLabel(ofPage: place.firstPage),
            page: pageLabel(place.firstPage), fraction: place.fraction(pageCount: pageCount), withNote: withNote)
        var added: BookRecord.Highlight?
        changeHighlights { added = $0.addHighlight(draft, style: .lastUsed) }
        highlightHost?.highlightClearSelection()
        highlightHost?.highlightAnnounce(String(localized: "Highlighted"))
        if withNote, let added { highlightHost?.highlightEditNote(added) }
    }

    func setHighlightStyle(id: String, style: BookRecord.HighlightStyle) {
        BookRecord.HighlightStyle.lastUsed = style // the next one takes it too
        changeHighlights { $0.updateHighlight(id: id) { $0.style = style } }
    }

    func setHighlightNote(id: String, note: String) {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        changeHighlights { $0.updateHighlight(id: id) { $0.note = trimmed.isEmpty ? nil : note } }
    }

    func removeHighlight(id: String) {
        changeHighlights { $0.highlightList.removeAll { $0.id == id } }
        highlightHost?.highlightAnnounce(String(localized: "Highlight removed"))
    }

    func editHighlightNote(id: String) {
        guard let highlight = state.highlights.first(where: { $0.id == id }) else { return }
        highlightHost?.highlightEditNote(highlight)
    }

    func exportHighlights() {
        guard !state.highlights.isEmpty else { return }
        let markdown = HighlightExport.markdown(title: state.title, author: state.author, highlights: state.highlights)
        highlightHost?.highlightExport(markdown, filename: HighlightExport.filename(title: state.title))
    }

    /// The highlight at a point on a page (page coordinates): a click or
    /// tap there offers its colours, note and removal.
    func highlight(at point: CGPoint, on page: PDFPage) -> BookRecord.Highlight? {
        guard let id = highlightLayer.highlightID(at: point, on: page) else { return nil }
        return state.highlights.first { $0.id == id }
    }

    /// Where a highlight begins on its page, to hang its menu there.
    func firstLine(of highlight: BookRecord.Highlight) -> (page: PDFPage, bounds: CGRect)? {
        highlightLayer.firstLine(of: highlight.id)
    }

    /// Draws the highlights on the pages (again after any change).
    func drawHighlights() {
        guard let host = highlightHost else { return }
        highlightLayer.draw(record.highlightList, in: document) { host.highlightPaint($0, style: $1) }
    }
}
