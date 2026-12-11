import Foundation

// A book's annotations (its bookmarks, and its highlights and notes) as one
// value: every change to them is made here, and two devices' copies are
// merged here, so that they can be kept in step through iCloud
// (PlatenReader/Shared/AnnotationSync.swift; docs/per-book-data.md).
//
// The rules of the merge, chosen to be simple and to end the same on every
// device whichever order the copies meet in:
//
// - Everything either device has is kept (a bookmark is known by its place,
//   a highlight by its id).
// - A highlight changed on both devices keeps the later change (its colour
//   and note together): "latest edit wins".
// - Removing something leaves a small record of the removal and its time.
//   The removal wins over a copy last changed before it, and loses to one
//   changed after it (so a note edited on the iPad after the highlight was
//   removed on the phone brings the highlight back, rather than losing the
//   note). Removal records are dropped after 180 days: a device that has
//   been away longer than that would hand the item back.
//
// Times are whole seconds, as they are in the files (ISO 8601) and in
// iCloud, so a copy reads the same wherever it has been.

extension BookRecord {
    /// A bookmark or highlight the reader removed, and when.
    public struct Deletion: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case bookmark, highlight }
        public var kind: Kind
        /// The bookmark's place (`cfi`), or the highlight's `id`.
        public var id: String
        public var time: Date

        public init(kind: Kind, id: String, time: Date) {
            self.kind = kind
            self.id = id
            self.time = time
        }
    }

    /// How long a removal is remembered.
    public static let deletionLifetime: TimeInterval = 180 * 24 * 3600

    /// A book's bookmarks, highlights and removals together.
    public struct Annotations: Equatable, Sendable {
        public var bookmarks: [Bookmark]
        public var highlights: [Highlight]
        public var deleted: [Deletion]

        public init(bookmarks: [Bookmark] = [], highlights: [Highlight] = [], deleted: [Deletion] = []) {
            self.bookmarks = bookmarks
            self.highlights = highlights
            self.deleted = deleted
        }

        public var isEmpty: Bool { bookmarks.isEmpty && highlights.isEmpty && deleted.isEmpty }
    }

    /// The record's annotations, read or replaced as one.
    public var annotations: Annotations {
        get { Annotations(bookmarks: bookmarks, highlights: highlightList, deleted: deletionList) }
        set {
            bookmarks = newValue.bookmarks
            highlightList = newValue.highlights
            deletionList = newValue.deleted
        }
    }
}

extension BookRecord.Highlight {
    /// When the highlight was last changed (or made, if never changed).
    public var changed: Date { modified ?? created }
}

extension Date {
    /// The time to the whole second, as the files and iCloud keep it.
    var wholeSecond: Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded()) }
}

// MARK: - Changes the reader makes

extension BookRecord {
    /// Adds a bookmark, keeping the list in reading order. Returns false if
    /// that place is already bookmarked.
    @discardableResult
    public mutating func add(_ bookmark: Bookmark, now: Date = Date()) -> Bool {
        guard !bookmarks.contains(where: { $0.cfi == bookmark.cfi }) else { return false }
        var bookmark = bookmark
        // Later than any removal of the same place, so that this adding is
        // what lasts.
        bookmark.created = stamp(now, after: forget(.bookmark, bookmark.cfi))
        bookmarks.append(bookmark)
        bookmarks.sort(by: Annotations.inReadingOrder)
        return true
    }

    /// Removes the bookmarks that match, remembering that they were removed.
    public mutating func removeBookmarks(now: Date = Date(), where matches: (Bookmark) -> Bool) {
        for bookmark in bookmarks where matches(bookmark) {
            remember(.bookmark, bookmark.cfi, at: stamp(now, after: bookmark.created))
        }
        bookmarks.removeAll(where: matches)
    }

    /// Adds a highlight, keeping the list in reading order, and returns it.
    /// Highlighting exactly the same words again gives the existing
    /// highlight the new style instead.
    @discardableResult
    public mutating func add(_ highlight: Highlight, now: Date = Date()) -> Highlight {
        if let existing = highlightList.first(where: { $0.cfi == highlight.cfi }) {
            updateHighlight(id: existing.id, now: now) { $0.style = highlight.style }
            return highlightList.first { $0.id == existing.id } ?? existing
        }
        var highlight = highlight
        highlight.created = now.wholeSecond
        var list = highlightList
        list.append(highlight)
        list.sort(by: Annotations.inReadingOrder)
        highlightList = list
        return highlight
    }

    /// Changes one highlight (by its id), noting when; does nothing if it
    /// has gone.
    public mutating func updateHighlight(id: String, now: Date = Date(), _ change: (inout Highlight) -> Void) {
        guard let i = highlightList.firstIndex(where: { $0.id == id }) else { return }
        var highlight = highlightList[i]
        change(&highlight)
        guard highlight != highlightList[i] else { return }
        highlight.modified = stamp(now, after: highlightList[i].changed)
        highlightList[i] = highlight
    }

    /// Removes a highlight, remembering that it was removed.
    public mutating func removeHighlight(id: String, now: Date = Date()) {
        guard let highlight = highlightList.first(where: { $0.id == id }) else { return }
        remember(.highlight, id, at: stamp(now, after: highlight.changed))
        highlightList.removeAll { $0.id == id }
    }

    /// `now` to the whole second, but always after `earlier`: two changes
    /// to one thing within a second must still have an order.
    private func stamp(_ now: Date, after earlier: Date?) -> Date {
        guard let earlier else { return now.wholeSecond }
        return max(now.wholeSecond, earlier.wholeSecond.addingTimeInterval(1))
    }

    private mutating func remember(_ kind: Deletion.Kind, _ id: String, at time: Date) {
        _ = forget(kind, id)
        deletionList.append(Deletion(kind: kind, id: id, time: time))
    }

    /// Drops the record of a removal (the thing is back), returning its time.
    private mutating func forget(_ kind: Deletion.Kind, _ id: String) -> Date? {
        let time = deletionList.first { $0.kind == kind && $0.id == id }?.time
        if time != nil { deletionList.removeAll { $0.kind == kind && $0.id == id } }
        return time
    }
}

// MARK: - Two devices' copies, merged

extension BookRecord.Annotations {
    public typealias Bookmark = BookRecord.Bookmark
    public typealias Highlight = BookRecord.Highlight
    public typealias Deletion = BookRecord.Deletion

    /// This copy and another, merged by the rules at the top of this file.
    /// The result is the same whichever copy is asked, and merging it again
    /// with either changes nothing, so every device settles on it.
    public func merged(with other: BookRecord.Annotations, now: Date = Date()) -> BookRecord.Annotations {
        // The latest removal of each thing, from either copy.
        var removals: [String: Deletion] = [:]
        for deletion in deleted + other.deleted {
            let key = deletion.kind.rawValue + ":" + deletion.id
            if let known = removals[key], known.time >= deletion.time { continue }
            removals[key] = deletion
        }

        // Every bookmark, by place. The same place in both: the one added
        // later (they differ only if it was removed and added again).
        var marks: [String: Bookmark] = [:]
        for bookmark in bookmarks + other.bookmarks {
            if let known = marks[bookmark.cfi], !Self.replaces(bookmark, known) { continue }
            marks[bookmark.cfi] = bookmark
        }

        // Every highlight, by id. In both: the one changed later.
        var lights: [String: Highlight] = [:]
        for highlight in highlights + other.highlights {
            if let known = lights[highlight.id], !Self.replaces(highlight, known) { continue }
            lights[highlight.id] = highlight
        }

        // A removal takes the thing with it unless the thing was changed
        // (or added again) afterwards, in which case the removal goes.
        for (key, removal) in removals {
            switch removal.kind {
            case .bookmark:
                guard let bookmark = marks[removal.id] else { continue }
                if removal.time >= bookmark.created { marks[removal.id] = nil } else { removals[key] = nil }
            case .highlight:
                guard let highlight = lights[removal.id] else { continue }
                if removal.time >= highlight.changed { lights[removal.id] = nil } else { removals[key] = nil }
            }
        }

        let oldest = now.addingTimeInterval(-BookRecord.deletionLifetime)
        return BookRecord.Annotations(
            bookmarks: marks.values.sorted(by: Self.inReadingOrder),
            highlights: lights.values.sorted(by: Self.inReadingOrder),
            deleted: removals.values.filter { $0.time >= oldest }
                .sorted { ($0.time, $0.kind.rawValue, $0.id) < ($1.time, $1.kind.rawValue, $1.id) })
    }

    /// Whether `new` should replace `known` (the same bookmark from the
    /// other copy): the later one, and on a tie the same one on every
    /// device (by its words), so that two devices never disagree for ever.
    private static func replaces(_ new: Bookmark, _ known: Bookmark) -> Bool {
        if new.created != known.created { return new.created > known.created }
        return new.snippet > known.snippet
    }

    private static func replaces(_ new: Highlight, _ known: Highlight) -> Bool {
        if new.changed != known.changed { return new.changed > known.changed }
        return (new.style.rawValue, new.note ?? "") > (known.style.rawValue, known.note ?? "")
    }

    /// Reading order: by how far through the book, then by which was made
    /// first, then by place or id (so the order never depends on chance).
    static func inReadingOrder(_ a: Bookmark, _ b: Bookmark) -> Bool {
        (a.fraction ?? 0, a.created, a.cfi) < (b.fraction ?? 0, b.created, b.cfi)
    }

    static func inReadingOrder(_ a: Highlight, _ b: Highlight) -> Bool {
        (a.fraction ?? 0, a.created, a.id) < (b.fraction ?? 0, b.created, b.id)
    }
}
