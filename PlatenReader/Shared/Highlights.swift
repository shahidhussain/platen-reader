import Foundation
import PlatenCore
import SwiftUI

// Highlights and notes (docs/per-book-data.md): a passage underlined (the
// default) or marked in one of four colours, with an optional note. Swift
// keeps them in the book's record (BookRecord.Highlight); highlights.js
// draws them on the page.
// Books that flow only: fixed-layout books and PDFs have none.

/// What a reader that has highlights can be asked to do (books, through
/// `BookSession`). The menus, the selection's menu, the highlight's own menu
/// and the Highlights tab all go through this.
protocol HighlightCommands: AnyObject {
    var state: ReaderState { get }
    /// Highlights the selected words in the last colour used; with a note,
    /// the note editor then opens for it.
    func highlightSelection(withNote: Bool)
    func setHighlightStyle(id: String, style: BookRecord.HighlightStyle)
    /// Sets or clears (empty) a highlight's note.
    func setHighlightNote(id: String, note: String)
    func removeHighlight(id: String)
    /// Opens the note editor for a highlight (each app shows it its own way).
    func editHighlightNote(id: String)
    /// Saves or shares the highlights as Markdown (each app its own way).
    func exportHighlights()
}

extension BookRecord.HighlightStyle {
    /// The name in menus.
    var label: String {
        switch self {
        case .yellow: return String(localized: "Yellow")
        case .green: return String(localized: "Green")
        case .blue: return String(localized: "Blue")
        case .pink: return String(localized: "Pink")
        case .underline: return String(localized: "Underline")
        }
    }

    /// The colour in menus and the Highlights list (the same as on the page,
    /// highlights.js).
    var colour: Color {
        switch self {
        case .yellow: return Color(red: 1, green: 0.82, blue: 0.25)
        case .green: return Color(red: 0.48, green: 0.85, blue: 0.56)
        case .blue: return Color(red: 0.42, green: 0.71, blue: 1)
        case .pink: return Color(red: 1, green: 0.56, blue: 0.75)
        case .underline: return Color(red: 0.85, green: 0.28, blue: 0.06)
        }
    }

    /// The style the next highlight takes: the last one chosen, for every
    /// book (settings are global), and the underline until one is chosen.
    static var lastUsed: Self {
        get { AppDefaults.store.string(forKey: "highlightStyle").flatMap(Self.init) ?? .underline }
        set { AppDefaults.store.set(newValue.rawValue, forKey: "highlightStyle") }
    }
}

/// A book's highlights and notes as Markdown, to keep in other apps (the
/// condition the spec set for adding highlights: no lock-in). Each passage is
/// quoted under its chapter, with its printed page where the book has one,
/// then the note.
enum HighlightExport {
    static func markdown(title: String, author: String, highlights: [BookRecord.Highlight]) -> String {
        var lines: [String] = []
        let name = title.isEmpty ? String(localized: "Untitled") : title
        lines.append("# \(name)")
        if !author.isEmpty { lines += ["", author] }
        var chapter: String?? = .none // nothing written yet
        for highlight in highlights {
            if chapter != .some(highlight.chapter) {
                chapter = .some(highlight.chapter)
                if let heading = highlight.chapter, !heading.isEmpty { lines += ["", "## \(heading)"] }
            }
            lines.append("")
            lines += highlight.text.components(separatedBy: .newlines).map { "> \($0)" }
            if let page = highlight.page, !page.isEmpty { lines += [">", "> — \(String(localized: "p. \(page)"))"] }
            if let note = highlight.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                lines += [""] + note.components(separatedBy: .newlines)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The exported file's name: the book's title, made safe for a file name.
    static func filename(title: String) -> String {
        let base = title.isEmpty ? String(localized: "Untitled") : title
        let safe = base.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        return String(localized: "\(String(safe.prefix(80))) – Highlights") + ".md"
    }
}
