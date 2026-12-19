import AppKit
import Combine
import PlatenCore
import SwiftUI
import WebKit
import os

// Getting text out: Copy with Citation and the context menu. (Contents,
// jumps, bookmarks and find in book are the session's and the base
// class's.)
extension ReaderViewController {
    // MARK: - Getting text out

    /// The selected text followed by a citation line: author, title,
    /// chapter, and printed page where available. Plain and rich text.
    func copyWithCitation() {
        guard let selection = state.selection else { return }
        copyCitation(of: selection)
    }

    /// Adds Platen's items to WebKit's context menu (which already has Look
    /// Up, Translate, Copy and Share) and removes browser-only items.
    func customiseContextMenu(_ menu: NSMenu) {
        let browserOnly: Set<String> = [
            "WKMenuItemIdentifierReload", "WKMenuItemIdentifierGoBack", "WKMenuItemIdentifierGoForward",
            "WKMenuItemIdentifierOpenFrameInNewWindow", "WKMenuItemIdentifierOpenLinkInNewWindow",
            "WKMenuItemIdentifierDownloadLinkedFile", "WKMenuItemIdentifierOpenImageInNewWindow",
            "WKMenuItemIdentifierDownloadImage", "WKMenuItemIdentifierOpenMediaInNewWindow",
            "WKMenuItemIdentifierDownloadMedia",
        ]
        for item in menu.items where browserOnly.contains(item.identifier?.rawValue ?? "") {
            menu.removeItem(item)
        }
        while menu.items.first?.isSeparatorItem == true { menu.removeItem(at: 0) }

        var items: [NSMenuItem] = []
        if let selection = state.selection {
            let copyIndex = menu.items.firstIndex { $0.identifier?.rawValue == "WKMenuItemIdentifierCopy" }
            let cite = NSMenuItem(title: String(localized: "Copy with Citation"), action: #selector(copyWithCitation(_:)), keyEquivalent: "")
            cite.target = self
            if let copyIndex { menu.insertItem(cite, at: copyIndex + 1) } else { items.append(cite) }
            let short = selection.text.count > 24 ? String(selection.text.prefix(24)) + "…" : selection.text
            let find = NSMenuItem(title: String(localized: "Search Book for “\(short)”"), action: #selector(searchForSelection(_:)), keyEquivalent: "")
            find.target = self
            items.append(find)
            if state.canHighlight {
                let highlight = NSMenuItem(title: String(localized: "Highlight"), action: #selector(highlightSelection(_:)), keyEquivalent: "")
                highlight.target = self
                let note = NSMenuItem(title: String(localized: "Add Note…"), action: #selector(addNoteToSelection(_:)), keyEquivalent: "")
                note.target = self
                items += [.separator(), highlight, note]
            }
            // Reading aloud from the sentence the selection begins in.
            if readAloudSource?.canReadAloud == true {
                let readAloud = NSMenuItem(title: String(localized: "Read Aloud from Here"),
                                           action: #selector(readAloudFromSelection(_:)), keyEquivalent: "")
                readAloud.target = self
                items += [.separator(), readAloud]
            }
        } else {
            let mark = NSMenuItem(title: state.isPageBookmarked ? String(localized: "Remove Bookmark") : String(localized: "Bookmark This Page"),
                                  action: #selector(toggleBookmark(_:)), keyEquivalent: "")
            mark.target = self
            let contents = NSMenuItem(title: String(localized: "Show Contents"), action: #selector(showContentsFromMenu(_:)), keyEquivalent: "")
            contents.target = self
            items += [mark, contents]
        }
        if !items.isEmpty {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            items.forEach(menu.addItem)
        }
    }
}
