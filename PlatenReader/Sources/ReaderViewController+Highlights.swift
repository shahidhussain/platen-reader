import AppKit
import PlatenCore
import SwiftUI
import UniformTypeIdentifiers

// Highlights and notes on the Mac (Shared/Highlights.swift has the shared
// part): the menu a click on a highlight brings up, the note sheet, and
// saving the Markdown export.
extension ReaderViewController {
    /// A click on a highlight: a menu under it with the colours (the one in
    /// use ticked), the note, Copy with Citation and Remove Highlight.
    func sessionShowHighlight(_ highlight: BookRecord.Highlight, at rect: CGRect?) {
        let menu = NSMenu()
        for style in BookRecord.HighlightStyle.allCases {
            let item = ActionMenuItem(title: style.label) { [weak self] in
                self?.session.setHighlightStyle(id: highlight.id, style: style)
            }
            item.image = Self.swatch(style)
            item.state = style == highlight.style ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: highlight.note == nil ? String(localized: "Add Note…") : String(localized: "Edit Note…")) { [weak self] in
            self?.sessionEditNote(highlight)
        })
        menu.addItem(ActionMenuItem(title: String(localized: "Copy with Citation")) { [weak self] in
            self?.copyCitation(of: ReaderState.Selection(text: highlight.text, chapter: highlight.chapter ?? "", page: highlight.page))
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: String(localized: "Remove Highlight")) { [weak self] in
            self?.session.removeHighlight(id: highlight.id)
        })
        // Hung just below the words clicked (the web view is flipped: y
        // grows downwards), or in the middle if the page could not say.
        let place = rect.map { NSPoint(x: $0.minX, y: $0.maxY + 4) }
            ?? NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
        menu.popUp(positioning: nil, at: place, in: webView)
    }

    /// The note editor, as a sheet on the book's window.
    func sessionEditNote(_ highlight: BookRecord.Highlight) {
        var sheet: NSViewController?
        let editor = HighlightNoteEditor(highlight: highlight) { [weak self] note in
            if let sheet { self?.dismiss(sheet) }
            if let note { self?.session.setHighlightNote(id: highlight.id, note: note) }
        }
        let controller = NSHostingController(rootView: editor)
        sheet = controller
        presentAsSheet(controller)
    }

    /// Export Highlights: a Save panel for the Markdown file.
    func sessionExportHighlights(_ markdown: String, filename: String) {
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
