import Foundation
import PlatenCore
import SwiftUI

/// What a reader can be asked to do, whatever it is showing: a book (through
/// `BookSession` and reader.js) or a PDF (through PDFKit). The overlay, the
/// contents panel, the menus and the keyboard all speak to a reader through
/// this, so each is written once and works for both.
protocol ReaderCommands: AnyObject {
    var state: ReaderState { get }

    func turn(_ turn: PageTurn)
    /// A jump through the contents, a bookmark or a search result. The reader
    /// remembers where it was, for the Back button. `keepOrigin`: stepping
    /// through search results keeps Back pointing at where the reader was
    /// before the first result.
    func jump(to target: String, keepOrigin: Bool)
    /// A jump with the slider, to a fraction of the way through.
    func jump(toFraction fraction: Double)
    /// Back to where the reader was before the latest jump.
    func goBack()
    func previousChapter()
    func nextChapter()
    func toggleBookmark()
    func removeBookmark(cfi: String)
    func search(_ query: String)
    func goToHit(_ hit: ReaderState.SearchHit)
    /// The contents panel closed: search highlights are temporary and go.
    func searchPanelClosed()
    /// The Layout choice. Scroll or pages is one setting for every book and
    /// PDF (spec, "Reading modes and layout"), so this changes the setting;
    /// every open reader then follows it (`followFlowSetting`).
    func setLayout(_ layout: ReadingLayout)
    /// The reading-mode setting changed (in this reader or another): show
    /// this book or PDF that way.
    func followFlowSetting(_ flow: ReadingFlow)
    /// What does this reader's highlights, if it has them: a book's session
    /// (the reader itself: the default below), or a PDF's model, which its
    /// reader gives.
    var highlightCommands: HighlightCommands? { get }
}

extension ReaderCommands {
    var highlightCommands: HighlightCommands? { self as? HighlightCommands }

    /// Find Next / Find Previous: moves through the search results, wrapping
    /// round. Returns false when there are none (the caller then opens the
    /// search panel instead).
    @discardableResult
    func stepThroughHits(by step: Int) -> Bool {
        let hits = state.allHits
        guard !hits.isEmpty else { return false }
        let current = hits.firstIndex { $0.id == state.currentHitID }
        let next = current.map { ($0 + step + hits.count) % hits.count } ?? (step > 0 ? 0 : hits.count - 1)
        goToHit(hits[next])
        return true
    }
}

extension OverlayActions {
    /// The overlay's buttons and slider, wired to a reader. Showing the
    /// contents panel and keeping the overlay up are the app's own business
    /// (they differ between the Mac and iOS), so they are passed in.
    init(commands: ReaderCommands, toggleContents: @escaping () -> Void, interacted: @escaping () -> Void) {
        self.init(
            previousPage: { [weak commands] in commands?.turn(.prev) },
            nextPage: { [weak commands] in commands?.turn(.next) },
            goToFraction: { [weak commands] fraction in commands?.jump(toFraction: fraction) },
            goBack: { [weak commands] in commands?.goBack() },
            toggleContents: toggleContents,
            setLayout: { [weak commands] layout in commands?.setLayout(layout) },
            toggleBookmark: { [weak commands] in commands?.toggleBookmark() },
            interacted: interacted)
    }
}

extension ContentsActions {
    /// The contents panel, wired to a reader. Choosing a chapter or bookmark
    /// closes the panel; search results keep it open so the reader can step
    /// through them.
    init(commands: ReaderCommands) {
        let state = commands.state
        self.init(
            goToTOCItem: { [weak commands, weak state] item in
                commands?.jump(to: item.href, keepOrigin: false)
                state?.sidebarVisible = false
            },
            goToBookmark: { [weak commands, weak state] bookmark in
                commands?.jump(to: bookmark.cfi, keepOrigin: false)
                state?.sidebarVisible = false
            },
            removeBookmark: { [weak commands] bookmark in commands?.removeBookmark(cfi: bookmark.cfi) },
            search: { [weak commands] query in commands?.search(query) },
            goToHit: { [weak commands] hit in commands?.goToHit(hit) },
            close: { [weak state] in state?.sidebarVisible = false })
        // Books that have highlights: their tab's actions.
        if let highlighter = commands.highlightCommands {
            goToHighlight = { [weak commands, weak state] highlight in
                commands?.jump(to: highlight.cfi, keepOrigin: false)
                state?.sidebarVisible = false
            }
            // (`highlighter` is held weakly by each: a PDF's model belongs
            // to its reader.)
            // The note editor takes the panel's place.
            editHighlightNote = { [weak highlighter, weak state] highlight in
                state?.sidebarVisible = false
                highlighter?.editHighlightNote(id: highlight.id)
            }
            removeHighlight = { [weak highlighter] highlight in highlighter?.removeHighlight(id: highlight.id) }
            exportHighlights = { [weak highlighter] in highlighter?.exportHighlights() }
        }
    }
}
