import AppKit
import PlatenCore
import SwiftUI
import UniformTypeIdentifiers

// Highlights and notes on the Mac, for books and PDFs alike
// (Shared/Highlights.swift has the shared part): the menu a click on a
// highlight brings up, the note sheet, saving the Markdown export, and Copy
// with Citation. What is done to a highlight goes through the reader's
// `commands.highlightCommands` (a book's session, a PDF's model).
extension ReaderBaseViewController {
    /// A click on a highlight: a menu with the colours (the one in use
    /// ticked), the note, Copy with Citation and Remove Highlight.
    func highlightMenu(for highlight: BookRecord.Highlight) -> NSMenu {
        let menu = NSMenu()
        for style in BookRecord.HighlightStyle.allCases {
            let item = ActionMenuItem(title: style.label) { [weak self] in
                self?.commands.highlightCommands?.setHighlightStyle(id: highlight.id, style: style)
            }
            item.image = Self.swatch(style)
            item.state = style == highlight.style ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: highlight.note == nil ? String(localized: "Add Note…") : String(localized: "Edit Note…")) { [weak self] in
            self?.editNote(of: highlight)
        })
        menu.addItem(ActionMenuItem(title: String(localized: "Copy with Citation")) { [weak self] in
            self?.copyCitation(of: ReaderState.Selection(text: highlight.text, chapter: highlight.chapter ?? "", page: highlight.page))
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: String(localized: "Remove Highlight")) { [weak self] in
            self?.commands.highlightCommands?.removeHighlight(id: highlight.id)
        })
        return menu
    }

    /// The note editor, as a sheet on the book's window.
    func editNote(of highlight: BookRecord.Highlight) {
        var sheet: NSViewController?
        let editor = HighlightNoteEditor(highlight: highlight) { [weak self] note in
            if let sheet { self?.dismiss(sheet) }
            if let note { self?.commands.highlightCommands?.setHighlightNote(id: highlight.id, note: note) }
        }
        let controller = NSHostingController(rootView: editor)
        sheet = controller
        presentAsSheet(controller)
    }

    /// Export Highlights: a Save panel for the Markdown file.
    func saveHighlights(_ markdown: String, filename: String) {
        guard let window = view.window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = filename
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try markdown.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    /// A small circle of the highlight's colour, for the menu.
    private static func swatch(_ style: BookRecord.HighlightStyle) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(style.colour).setFill()
            if style == .underline {
                NSBezierPath(rect: NSRect(x: 0, y: 1, width: rect.width, height: 2)).fill()
            } else {
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            }
            return true
        }
    }

    // MARK: - Copy with Citation

    /// Copy with Citation for any passage (a selection's, a highlight's):
    /// the words, then a citation line (author, title, chapter, and printed
    /// page where available). Plain and rich text.
    func copyCitation(of selection: ReaderState.Selection) {
        let citation = Citation(selection: selection, author: state.author, title: state.title)
        let plain = citation.plainText

        // Rich text: the same, with the book's title in italics.
        let rich = NSMutableAttributedString(string: citation.quote)
        if !citation.parts.isEmpty {
            let base = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            let italic = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
            rich.append(NSAttributedString(string: "\n— "))
            for (i, part) in citation.parts.enumerated() {
                if i > 0 { rich.append(NSAttributedString(string: ", ")) }
                rich.append(NSAttributedString(string: part, attributes: [.font: i == citation.titleIndex ? italic : base]))
            }
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let rtf = try? rich.data(from: NSRange(location: 0, length: rich.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        pasteboard.declareTypes([.string] + (rtf == nil ? [] : [.rtf]), owner: nil)
        pasteboard.setString(plain, forType: .string)
        if let rtf { pasteboard.setData(rtf, forType: .rtf) }
    }
}

/// A menu item that runs a closure when chosen.
final class ActionMenuItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func choose() { run() }
}
