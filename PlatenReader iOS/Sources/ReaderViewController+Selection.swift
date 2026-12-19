import UIKit
import UniformTypeIdentifiers

/// The menu over a text selection in a book (iOS), beside the system's own
/// Copy, Look Up, Translate and Share: Copy with Citation and Search Book
/// for "…", as the Mac has them (plan, phase 5), and Read Aloud from Here. The selection itself, its
/// chapter and page come from the shell (`ReaderState.selection`); the
/// citation's wording is shared with the Mac (`Citation`).
extension ReaderViewController {
    /// The two commands, added to the selection's menu by `buildMenu`
    /// (ReaderViewController.swift) while some text is selected.
    func selectionMenu() -> UIMenu? {
        guard let selection = state.selection, !selection.text.isEmpty else { return nil }
        let copy = UIAction(title: String(localized: "Copy with Citation"), image: UIImage(systemName: "quote.opening")) { [weak self] _ in
            self?.copyWithCitation()
        }
        // The menu names what will be searched for, shortened as the Mac's does.
        let words = selection.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let shown = words.count > 24 ? String(words.prefix(24)) + "…" : words
        let search = UIAction(title: String(localized: "Search Book for “\(shown)”"),
                              image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
            self?.searchForSelection()
        }
        // Highlight first: it is what a reader marking a passage wants, in
        // the colour last used (a tap on the highlight changes it).
        var children: [UIMenuElement] = [copy, search]
        if state.canHighlight {
            let highlight = UIAction(title: String(localized: "Highlight"), image: UIImage(systemName: "highlighter")) { [weak self] _ in
                self?.session.highlightSelection(withNote: false)
            }
            let note = UIAction(title: String(localized: "Add Note"), image: UIImage(systemName: "note.text.badge.plus")) { [weak self] _ in
                self?.session.highlightSelection(withNote: true)
            }
            children = [highlight, note] + children
        }
        // Reading aloud from the sentence the selection begins in.
        if offersReadAloudFromSelection {
            children.append(UIAction(title: String(localized: "Read Aloud from Here"),
                                     image: UIImage(systemName: "speaker.wave.2")) { [weak self] _ in
                self?.readAloudFromSelection()
            })
        }
        // No Share of our own: iOS puts its Share… in this menu already, and
        // two would be confusing.
        return UIMenu(options: .displayInline, children: children)
    }

    /// The selection in quotation marks with where it is from, as plain
    /// text and as rich text with the book's title in italics, so a notes
    /// app or a mail keeps the italics and a plain field gets the plain form.
    func copyWithCitation() {
        guard let selection = state.selection else { return }
        copyCitation(of: selection)
    }

    /// Opens the Search tab and searches the book for the selected words.
    func searchForSelection() {
        guard let text = state.selection?.text else { return }
        showSidebar(tab: .search)
        session.search(String(text.prefix(200)))
    }
}
