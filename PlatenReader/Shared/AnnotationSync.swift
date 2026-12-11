import Foundation
import PlatenCore

// Bookmarks, highlights and notes across the reader's devices, through
// iCloud key-value storage (CloudSync.swift: the store and the one setting,
// shared with the reading position).
//
// Each book that has any has one entry, under its identity key:
//
//     "ann.<key>" → zlib( {"v":1, "t":1765190000, "b":[…], "h":[…], "x":[…]} )
//
// - b: its bookmarks, h: its highlights (as in the book's own file, with
//   times as seconds since 1970), x: what was removed and when;
// - t: when the entry was written, so the least recently changed go first
//   when room is short.
//
// The entry is the merge of every device's copy (BookAnnotations.swift, in
// PlatenCore, has the rules: everything is kept, the later edit wins, a
// removal removes it everywhere). A device brings a book in step when it
// opens the book, when the reader changes something, and when another
// device's change arrives while the book is open: it merges its own copy
// with the entry, keeps the result, and writes the entry if it differs.
// A missing entry only means "nothing shared yet": it never removes
// anything.
//
// Room: Apple allows 1 MB in all. The places take about 75 KB of it at most
// (PositionSync); annotations keep to 600 KB, compressed (text shrinks to
// about a third), which is some thousands of highlights. Past that, the
// books changed longest ago stop being shared (their entries are removed;
// each device keeps its own copy, and they are shared again when next
// changed). One book's entry over 150 KB is not shared at all.

/// What is written to iCloud for one book.
private struct CloudAnnotations: Codable {
    var version = 1
    var time: Date
    var bookmarks: [BookRecord.Bookmark]
    var highlights: [BookRecord.Highlight]
    var deleted: [BookRecord.Deletion]

    enum CodingKeys: String, CodingKey {
        case version = "v", time = "t", bookmarks = "b", highlights = "h", deleted = "x"
    }

    var annotations: BookRecord.Annotations {
        BookRecord.Annotations(bookmarks: bookmarks, highlights: highlights, deleted: deleted)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()

    /// The entry as stored: JSON, compressed.
    var data: Data? {
        guard let json = try? Self.encoder.encode(self) else { return nil }
        return try? (json as NSData).compressed(using: .zlib) as Data
    }

    init(_ annotations: BookRecord.Annotations, time: Date) {
        self.time = time
        bookmarks = annotations.bookmarks
        highlights = annotations.highlights
        deleted = annotations.deleted
    }

    /// Nil for anything unreadable (or written by a later version in a way
    /// this one cannot read): it is then left alone, as if not there.
    init?(data: Data) {
        guard let json = try? (data as NSData).decompressed(using: .zlib) as Data,
              let entry = try? Self.decoder.decode(CloudAnnotations.self, from: json) else { return nil }
        self = entry
    }
}

final class AnnotationSync {
    static let shared = AnnotationSync()

    /// The key prefix of the entries.
    static let prefix = "ann."
    /// The most all entries may take together, in bytes.
    static let defaultBudget = 600_000
    /// The most one book's entry may take.
    static let entryLimit = 150_000
    /// The most books with an entry (Apple allows 1,024 keys in all, and
    /// the places use up to 500).
    static let bookLimit = 400
    /// The least time between two writes of one book (Apple limits how
    /// often an app may write): a second change soon after the first waits.
    static let writeInterval: TimeInterval = 10

    /// Posted when another device's annotations arrive (`userInfo["keys"]`:
    /// the books), for the books that are open.
    static let didChangeNotification = Notification.Name("PlatenAnnotationSyncDidChange")

    private let sync: CloudSync
    private let budget: Int
    private let now: () -> Date
    /// What is waiting to be written, by book key.
    private var pending: [String: BookRecord.Annotations] = [:]
    private var lastWrite: [String: Date] = [:]

    init(sync: CloudSync = .shared, budget: Int = AnnotationSync.defaultBudget, now: @escaping () -> Date = Date.init) {
        self.sync = sync
        self.budget = budget
        self.now = now
        sync.onChange(prefix: Self.prefix) { [weak self] books in
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self, userInfo: ["keys": books])
        }
        sync.onTurnedOff { [weak self] in self?.pending.removeAll() }
    }

    // MARK: - Bringing a book in step

    /// What is shared for a book, if anything (and syncing is on).
    func cloudAnnotations(forKey key: String) -> BookRecord.Annotations? {
        guard sync.isEnabled, let data = sync.store.data(forKey: Self.prefix + key) else { return nil }
        return CloudAnnotations(data: data)?.annotations
    }

    /// Merges a book's annotations with what is shared: the record takes
    /// anything new from other devices (true is returned if it changed, for
    /// the caller to show and save), and the shared entry is written if
    /// this device had anything new for it. Does nothing with syncing off.
    @discardableResult
    func reconcile(_ record: inout BookRecord) -> Bool {
        guard sync.isEnabled else { return false }
        let local = record.annotations
        // What is waiting to be written counts as shared already.
        let shared = pending[record.key] ?? cloudAnnotations(forKey: record.key) ?? BookRecord.Annotations()
        let merged = local.merged(with: shared, now: now())
        if merged != shared { write(merged, key: record.key) }
        guard merged != local else { return false }
        record.annotations = merged
        return true
    }

    // MARK: - Writing

    /// Writes at once if this book has not been written for a while,
    /// otherwise when that while is up (or at `flush`, if sooner).
    private func write(_ annotations: BookRecord.Annotations, key: String) {
        pending[key] = annotations
        let wait = lastWrite[key].map { Self.writeInterval - now().timeIntervalSince($0) } ?? 0
        guard wait > 0 else { return flush(key: key) }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.flush(key: key) }
    }

    /// Writes what is waiting for a book now (the book is closing, or the
    /// app is going to the background).
    func flush(key: String) {
        guard sync.isEnabled, let annotations = pending.removeValue(forKey: key) else { return }
        let name = Self.prefix + key
        lastWrite[key] = now()
        // Nothing left at all (not even a removal to pass on): no entry.
        guard !annotations.isEmpty else { return sync.store.set(nil, forKey: name) }
        guard let data = CloudAnnotations(annotations, time: now()).data else { return }
        guard data.count <= Self.entryLimit else {
            log.info("annotations too large to share (\(data.count) bytes); kept on this device")
            return
        }
        sync.store.set(data, forKey: name)
        makeRoom(keeping: name)
    }

    /// Writes everything waiting.
    func flushAll() {
        for key in Array(pending.keys) { flush(key: key) }
    }

    /// Keeps within the room allowed, removing the entries written longest
    /// ago (never the one just written). Removing an entry removes nothing
    /// from any device: that book is simply not shared until it next changes.
    private func makeRoom(keeping kept: String) {
        let store = sync.store
        let entries = store.allKeys.filter { $0.hasPrefix(Self.prefix) }.map { key in
            (key: key, size: store.data(forKey: key)?.count ?? 0)
        }
        var total = entries.reduce(0) { $0 + $1.size }
        var count = entries.count
        guard total > budget || count > Self.bookLimit else { return }
        // Only now is it worth reading when each was written.
        let oldestFirst = entries.filter { $0.key != kept }.map { entry -> (key: String, size: Int, time: Date) in
            let time = store.data(forKey: entry.key).flatMap(CloudAnnotations.init(data:))?.time
            return (entry.key, entry.size, time ?? .distantPast) // unreadable entries go first
        }.sorted { $0.time < $1.time }
        for entry in oldestFirst where total > budget || count > Self.bookLimit {
            store.set(nil, forKey: entry.key)
            total -= entry.size
            count -= 1
        }
    }

    /// Settings › Advanced › Clear: removes every shared entry, with the
    /// local records. (Another device that still has a book's annotations
    /// shares them again when that book is next opened there.)
    func clear() {
        pending.removeAll()
        lastWrite.removeAll()
        sync.removeAll(prefix: Self.prefix)
    }
}
