import SwiftUI

/// Keeping a copy of one book on this device without making it a favourite
/// (asked for 23 Nov 2026; done 9 Dec 2026): a book's menu, on its cover in
/// a folder or in Recent Books, offers "Keep on This Device" (the Mac: "Keep
/// on This Mac") for a book stored somewhere else (iCloud Drive or another
/// cloud, a network share, a drive), and "Remove Copy" once it is kept.
///
/// The copy itself is `OfflineCopies`' work, as for favourites: made when
/// the book's place answers, made again when the original changes, opened
/// only when the original cannot be reached. A kept book goes on Recent
/// Books and is not dropped from it for age, since that is where it is
/// found while its own place is away; taking it off Recent Books lets go of
/// the copy too.
@MainActor
enum KeptBooks {
    static var list: RecentList { RecentList.kept }

    /// Called once as each app starts: Recent Books holds on to kept books.
    static func start() {
        RecentList.books.neverDropped = { item in RecentList.kept.contains(RecentItem.pathURL(item.path)) }
    }

    static func isKept(_ url: URL) -> Bool { list.contains(url) }

    /// Whether the menu offers keeping for a book at `url`: it is stored
    /// somewhere other than this device, and is not already copied here as
    /// a favourite (Settings › Offline › Keep Favourites on This Device).
    static func isOffered(for url: URL, storage: StorageKind? = nil) -> Bool {
        if isKept(url) { return true }
        var item = RecentItem(bookmark: Data(), name: url.lastPathComponent, path: url.path, lastOpened: Date())
        item.storage = storage
        guard OfflineCopies.isKeptElsewhere(item) else { return false }
        return !(OfflineCopies.shared.isEnabled && RecentList.favorites.contains(url))
    }

    /// A book in a folder: kept (and put on Recent Books, where it will be
    /// found), or let go. Call while the folder's access is held.
    static func toggle(_ url: URL) {
        if let item = list.item(at: url) { return list.remove(item) }
        list.addBook(url)
        if !RecentList.books.contains(url) { RecentList.books.addBook(url) }
    }

    /// A book on Recent Books or Favourites: its entry is copied, so this
    /// works even while the book is out of reach (the copy is made when its
    /// place next answers).
    static func toggle(_ item: RecentItem, from recents: RecentList) {
        let url = RecentItem.pathURL(item.path)
        if let here = list.item(at: url) { return list.remove(here) }
        list.add(copyOf: item, from: recents)
        if !RecentList.books.contains(url) { RecentList.books.add(copyOf: item, from: recents) }
    }

    /// A book was taken off Recent Books: its kept copy goes too (nothing
    /// would lead to it while its own place is away).
    static func removedFromRecents(_ item: RecentItem) {
        if let here = list.item(at: RecentItem.pathURL(item.path)) { list.remove(here) }
    }

    /// The menu item: "Keep on This Device" or "Remove Copy from This
    /// Device" (the names the Files app uses for the same idea are Keep
    /// Downloaded and Remove Download; ours say where, since a share is not
    /// a download).
    static func menuLabel(isKept: Bool) -> some View {
        #if os(macOS)
        isKept
            ? Label("Remove Copy from This Mac", systemImage: "xmark.circle")
            : Label("Keep on This Mac", systemImage: "arrow.down.circle")
        #else
        isKept
            ? Label("Remove Copy from This Device", systemImage: "xmark.circle")
            : Label("Keep on This Device", systemImage: "arrow.down.circle")
        #endif
    }
}
