import PlatenCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Highlights and notes on iOS, for books and PDFs alike
// (Shared/Highlights.swift has the shared part): the edit menu a tap on a
// highlight brings up, the note sheet, sharing the Markdown export, and Copy
// with Citation. What is done to a highlight goes through the reader's
// `commands.highlightCommands` (a book's session, a PDF's model).
extension ReaderBaseViewController: UIEditMenuInteractionDelegate {
    /// A tap on a highlight: the system's edit menu, as over a selection,
    /// with the colours (the one in use ticked), the note, Copy with Citation
    /// and Remove. `rect`: where the highlight is, in this view (nil: the
    /// middle).
    func showHighlightMenu(_ highlight: BookRecord.Highlight, at rect: CGRect?) {
        shownHighlight = highlight
        shownHighlightRect = rect ?? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        let interaction = highlightMenuInteraction ?? {
            let made = UIEditMenuInteraction(delegate: self)
            view.addInteraction(made)
            highlightMenuInteraction = made
            return made
        }()
        let place = shownHighlightRect ?? .zero
        interaction.presentEditMenu(with: UIEditMenuConfiguration(identifier: "highlight",
                                                                  sourcePoint: CGPoint(x: place.midX, y: place.minY)))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let highlight = shownHighlight else { return nil }
        let colours = BookRecord.HighlightStyle.allCases.map { style in
            // The edit menu's bar shows titles only (no images or ticks), so
            // the colour in use carries its tick in its title.
            UIAction(title: style == highlight.style ? "✓ " + style.label : style.label, image: Self.swatch(style),
                     state: style == highlight.style ? .on : .off) { [weak self] _ in
                self?.commands.highlightCommands?.setHighlightStyle(id: highlight.id, style: style)
            }
        }
        let note = UIAction(title: highlight.note == nil ? String(localized: "Add Note") : String(localized: "Edit Note"),
                            image: UIImage(systemName: "note.text")) { [weak self] _ in
            self?.editNote(of: highlight)
        }
        let copy = UIAction(title: String(localized: "Copy with Citation"), image: UIImage(systemName: "quote.opening")) { [weak self] _ in
            self?.copyCitation(of: ReaderState.Selection(text: highlight.text, chapter: highlight.chapter ?? "", page: highlight.page))
        }
        let remove = UIAction(title: String(localized: "Remove"), image: UIImage(systemName: "trash"),
                              attributes: .destructive) { [weak self] _ in
            self?.commands.highlightCommands?.removeHighlight(id: highlight.id)
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: colours), note, copy, remove])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        shownHighlightRect ?? .zero
    }

    /// The note editor, as a sheet (half height, the keyboard up).
    func editNote(of highlight: BookRecord.Highlight) {
        var sheet: UIViewController?
        let editor = HighlightNoteEditor(highlight: highlight) { [weak self] note in
            sheet?.dismiss(animated: true)
            if let note { self?.commands.highlightCommands?.setHighlightNote(id: highlight.id, note: note) }
        }
        let controller = UIHostingController(rootView: NavigationStack { editor.navigationBarTitleDisplayMode(.inline) })
        controller.sheetPresentationController?.detents = [.medium(), .large()]
        controller.sheetPresentationController?.prefersGrabberVisible = true
        sheet = controller
        topPresenter.present(controller, animated: true)
    }

    /// Export: the share sheet, with the Markdown as a file (Save to Files,
    /// Mail, Notes…).
    func shareHighlights(_ markdown: String, filename: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Highlights", isDirectory: true)
        let url = folder.appendingPathComponent(filename)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try markdown.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            log.error("Could not write the highlights: \(error.localizedDescription, privacy: .public)")
            return
        }
        let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        let presenter = topPresenter
        share.popoverPresentationController?.sourceView = presenter.view
        share.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 80,
                                                                 width: 1, height: 1)
        presenter.present(share, animated: true)
    }

    /// Whatever is showing on top (the contents panel, if it is open), to
    /// present from.
    private var topPresenter: UIViewController {
        var top: UIViewController = self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    /// A small circle of the highlight's colour (a line for an underline).
    private static func swatch(_ style: BookRecord.HighlightStyle) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { _ in
            UIColor(style.colour).setFill()
            if style == .underline {
                UIBezierPath(rect: CGRect(x: 1, y: 12, width: 14, height: 2.5)).fill()
            } else {
                UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 14, height: 14)).fill()
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    // MARK: - Copy with Citation

    /// Copy with Citation for any passage (a selection's, a highlight's):
    /// in quotation marks with where it is from, as plain text and as rich
    /// text with the book's title in italics, so a notes app or a mail
    /// keeps the italics and a plain field gets the plain form.
    func copyCitation(of selection: ReaderState.Selection) {
        let citation = Citation(selection: selection, author: state.author, title: state.title)
        var item: [String: Any] = [UTType.utf8PlainText.identifier: citation.plainText]
        if let rtf = Self.richText(citation) { item[UTType.rtf.identifier] = rtf }
        UIPasteboard.general.items = [item]
    }

    private static func richText(_ citation: Citation) -> Data? {
        let size = UIFont.systemFontSize
        let base = UIFont.systemFont(ofSize: size)
        let italic = UIFont.systemFont(ofSize: size).fontDescriptor.withSymbolicTraits(.traitItalic)
            .map { UIFont(descriptor: $0, size: size) } ?? base
        let rich = NSMutableAttributedString(string: citation.quote, attributes: [.font: base])
        if !citation.parts.isEmpty {
            rich.append(NSAttributedString(string: "\n— ", attributes: [.font: base]))
            for (index, part) in citation.parts.enumerated() {
                if index > 0 { rich.append(NSAttributedString(string: ", ", attributes: [.font: base])) }
                rich.append(NSAttributedString(string: part, attributes: [.font: index == citation.titleIndex ? italic : base]))
            }
        }
        return try? rich.data(from: NSRange(location: 0, length: rich.length),
                              documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }
}
