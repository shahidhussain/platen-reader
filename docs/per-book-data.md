# Per-book data format

Platen stores one JSON file per book:

```
~/Library/Application Support/Platen Reader/books/<key>.json
```

`key` is the first 32 hex digits of `SHA-256("<OPF unique identifier>|<fingerprint>")`. The fingerprint is `<file size>-<first 24 hex digits of SHA-256(first 64 KB + last 64 KB)>`. Because the key never depends on the path, it survives renames and moves.

```json
{
  "bookmarks" : [
    {
      "cfi" : "epubcfi(/6/8!/4/2/10/1:0)",
      "chapter" : "Chapter 1",
      "created" : "2026-11-09T13:55:10Z",
      "fraction" : 0.031,
      "page" : "4",
      "snippet" : "It was a bright cold day"
    }
  ],
  "fingerprint" : "325805-72f3a294043ff3286c947d3a",
  "highlights" : [
    {
      "cfi" : "epubcfi(/6/4!/4/12,/1:4,/1:64)",
      "chapter" : "Chapter 1",
      "created" : "2026-12-08T13:26:39Z",
      "fraction" : 0.002,
      "id" : "312E22D9-FF34-4A06-AAC4-69CC33462B5D",
      "note" : "Compare chapter 9",
      "page" : "4",
      "style" : "yellow",
      "text" : "It was a bright cold day in April"
    }
  ],
  "key" : "6999b1b98200e4b6899381de21a9a27e",
  "lastCFI" : "epubcfi(/6/4!/4,/22/1:364,/32/1:371)",
  "lastKnownPath" : "/Users/me/Books/novel.epub",
  "lastOpened" : "2026-11-09T13:55:10Z",
  "schemaVersion" : 1,
  "uniqueIdentifier" : "urn:uuid:…"
}
```

- In a bookmark, `chapter`, `page` and `fraction` are optional; `fraction` only orders the bookmarks list.
- `highlights` (added 8 Dec 2026, schema still 1) is absent when a book has none, and in files from before then. Each has an `id` made when it is added, the `cfi` of its range, its `style` (`yellow`, `green`, `blue`, `pink` or `underline`), the `text` as it read when marked, and optionally the reader's `note`, `chapter`, `page` and `fraction` (which only orders the list). Books that flow only: PDFs and fixed-layout books have none. They are exported as Markdown from the Highlights tab.
- A PDF's highlights (9 Dec 2026) are kept in the same list. Their `cfi` is not a CFI but the page and the characters on it, `page:12|12:340+25,13:0+18` (the first page, then a run of characters for each page the highlight touches: page index, start, length), so the leading `page:12` reads as a bookmark's place does. They are drawn over the pages in memory (`Shared/PDFHighlights.swift`); the PDF file is never changed.
- `lastKnownPath` is informational only and is never used to find the book.
- **PDFs** use the same file. The key uses `pdf:<document ID>` (the first part of the PDF trailer's `/ID`) in place of the OPF identifier. `lastPage` is the page shown when last read (counting from 0), `lastZoom` the zoom if the reader zoomed (absent when the page was fitted to the window), and each bookmark's `cfi` is `page:<index>`. `lastCFI` is not used.
- Older files may have `readingMode` (`paginated` or `scrolled`). It is ignored: scroll or pages is one setting for every book.
- Writes are atomic: Platen writes a temporary file and renames it over the old one. Saves after page turns are debounced by 0.75 s; closing the window saves immediately.
- `readAloudPlace` is the sentence read aloud was reading last (a book's CFI, or a PDF's `page:offset` in that page's text). Pressing the speaker on the page it is on starts from it, not from the page's top, so leaving a book while listening and coming back carries on where the voice was. Optional; it stays on this device (it is not part of the place shared through iCloud).
- `lastRead` is when the reader last moved to a new place in the book (not merely opened it), and `lastFraction` how far through the book that place is (0–1). Both are optional, and are kept to weigh this device's place against one read on another device (below).
- Settings > Advanced > Clear deletes the whole `books` folder, and the places shared through iCloud (below).

## Cross-device position (iCloud)

At the reader's request (8 Dec 2026), the last place in each book is shared between the reader's devices (iPhone, iPad, Mac) through iCloud key-value storage: a small store the system keeps in step between every device signed in to the same iCloud account. There is no login and no server: the device's own iCloud account is used, and the system's iCloud service does the syncing, so the app opens no connection of its own. With no iCloud account, or the setting off, nothing is read or written and books open where this device left them, as before. Bookmarks, highlights and notes are shared too since 10 Dec 2026 (next section); everything else stays on each device.

One entry per book, under the same key as its local file (so the same book matches on every device wherever its file is kept):

```
"pos.<key>" → {"p":"epubcfi(/6/14!/4/2/10/1:364)","f":0.6235,"t":1765190000,"d":"iPhone","i":"3fa9c1d2"}
```

- `p` is the place: the EPUB's CFI, or `page:<index>` for a PDF (with `z`, the zoom, when the reader zoomed).
- `f` is how far through the book (0–1, to four places), for the question below.
- `t` is when the reader reached that place (seconds since 1970).
- `d` is the device's name: on iOS its kind (`iPhone`, `iPad`), as iOS gives apps no other; on a Mac its name from System Settings › General › Sharing.
- `i` is a short random number for this installation of the app, made once, so a device never offers its own place back to itself.

An entry is about 150 bytes. Apple allows 1 MB and 1,024 keys for an app, so only the 500 most recently read books are kept: writing a new one removes the oldest (by `t`). Apple also limits how often an app may write, so a place is written when the book closes, when the app goes to the background or another app comes forward, and at most every 30 seconds while reading. The local file is still saved 0.75 s after each page turn, as before.

What happens when a book opens:

- No shared place (or one from this device): it opens where this device left it.
- This device has never opened the book: it opens at the shared place, without asking.
- The shared place is newer than this device's own (`lastRead`, else `lastOpened`) and somewhere else (another page of a PDF; half a percent or more of a book, about two pages of a novel): the book opens where this device left it and asks "Continue from iPhone at 62%?", with Continue and Stay. The page does not move until the reader chooses; Continue is a jump like any other, so Back returns. The same question comes if a newer place arrives while the book is open.
- Opening a book is not reading it: nothing is shared or dated until the reader moves to another page, and nothing while the question is waiting, so opening a book at an old place here never overwrites a newer one from another device.

Settings › Sync with iCloud (on by default; in the Mac's Settings › Advanced) turns it off: one switch for the place and for bookmarks, highlights and notes (`syncPositionWithICloud`, its first name). Settings › Advanced › Clear removes the shared places along with the local files. Automated runs (`PLATEN_TEST_HOME`) keep the shared places in memory, never in iCloud.

The iOS app and the Mac app (the Mac App Store build) share one store (`com.apple.developer.ubiquity-kvstore-identifier`: the team ID and the bundle ID they both use). Everyday Debug builds of the Mac app are signed ad hoc, which cannot carry iCloud, so they do not sync.

## Cross-device bookmarks, highlights and notes (iCloud)

At the reader's request (10 Dec 2026), a book's bookmarks, and its highlights and notes, are shared between the reader's devices in the same way and under the same switch (`Shared/AnnotationSync.swift`; the store and the setting are `Shared/CloudSync.swift`). One entry per book that has any:

```
"ann.<key>" → zlib( {"v":1,"t":1765190000,"b":[…bookmarks…],"h":[…highlights…],"x":[…removals…]} )
```

`b` and `h` are as in the book's own file (times as seconds since 1970); `x` is what was removed and when; `t` is when the entry was written. The JSON is compressed (text shrinks to about a third).

The entry is the merge of every device's copy (`PlatenCore/BookAnnotations.swift`, where every change to a book's annotations is also made):

- Everything either device has is kept: a bookmark is known by its place, a highlight by its `id`.
- A highlight changed on two devices keeps the later change (colour and note together): latest edit wins. A highlight's `modified` is when it was last changed; absent if never.
- Removing a bookmark or highlight leaves a record in the book's file, `deleted` (`kind`, the bookmark's `cfi` or the highlight's `id`, and `time`), so the other devices remove it too. A copy changed after the removal (a note edited on the iPad after the highlight was removed on the phone) brings it back rather than losing the edit. Removal records are dropped after 180 days; a device away for longer hands the item back.
- Times are whole seconds, and a change is always dated after the one before it, so the merge ends the same on every device whichever order the copies meet in.

A device brings a book in step when the book opens, when the reader changes a bookmark or highlight, and when another device's change arrives while the book is open (the lists and the page update at once). A missing entry only means "nothing shared yet": it never removes anything.

Room and timing: Apple allows 1 MB in all, of which the places use up to about 75 KB. Annotations keep to 600 KB and 400 books; past that, the books changed longest ago stop being shared (their entries are removed, each device keeps its own copy, and they are shared again when next changed). One book's entry over 150 KB is not shared. A book is written at most every 10 seconds, and when it closes or the app steps back.

Settings › Advanced › Clear removes the shared entries with the local files. Another device that still has a book's annotations shares them again when that book is next opened there, so to clear everywhere, clear on each device. Automated runs (`PLATEN_TEST_HOME`) keep the entries in memory, never in iCloud. The same book is needed on both devices, as for the place: annotations are keyed by the book's identity.

## Recents (iOS and Mac)

At the reader's request (15 Nov 2026), the iOS home screen keeps short lists for its tabs: Recent Books, the Home tab's folders (only folders the reader chose, not ones browsed into), and, at the reader's request (21 Nov 2026), Favourites (books marked from a cover's long-press menu, in a folder or in Recent Books):

```
~/Library/Application Support/Platen Reader/recents/books.json
~/Library/Application Support/Platen Reader/recents/folders.json
~/Library/Application Support/Platen Reader/recents/favorites.json
~/Library/Application Support/Platen Reader/recents/covers/<id>.jpg
```

Each entry has an `id`, a `bookmark` (the system's reference to the file or folder, which keeps permission to read it and is how it is found again), its `name`, the `path` it was at (to recognise it when opened again, and to show which folder it is in; never used to open it), `lastOpened`, and for books the `title` and `author` and whether a copy of the cover is kept (`hasCover`, a small JPEG in `covers/`, so the list shows it even when the book cannot be reached). At most 60 recent books and folders are kept, newest first (favourites are not trimmed). A long press on an item removes it, with its cover copy; nothing else about the book is touched.

Whether each item can be reached is checked in the background. Items on the device or in iCloud Drive need no connection to answer (iCloud's folders and file entries are kept on the device), so they look ready at once, never show "Reconnecting…", and are greyed only by a clear "not there", not by a slow answer. Their checks have a queue of their own, so shares out of reach do not hold them up (`StorageKind.answersLocally`, `RecentList.checkQueue(for:)`; 1 Jan 2027).

### On the Mac

At the reader's request (28 Nov 2026), the Mac has the same home screen (its Home window; docs/mac-folder-view-plan.md) and keeps the same lists, in the same files and the same form: Recent Books (a book joins it as it opens, from Finder, Home or File › Open), the folders the reader chose, and Favourites, with the cover copies. Favourites kept elsewhere are copied to the Mac too ("Offline copies" below; Settings › Advanced › Keep Favourites on This Mac). The Mac's own File › Open Recent menu is the system's, as before. On the Mac the bookmarks are made security-scoped, so the lists keep working when the Mac App Store build is sandboxed. Automated runs (`scripts/run-debug.sh`, the corpus checks) keep all of this in a throwaway place (`PLATEN_TEST_HOME`).

## Offline copies of favourites and kept books (iOS and Mac)

At the reader's request (25 Nov 2026), a favourite kept somewhere other than this device (iCloud Drive or another cloud, a network share, a drive) is copied to the device, so it can be read offline or away from the share:

```
~/Library/Application Support/Platen Reader/offline/<favourite id>/<file name>
```

The copy is made when the book is marked as a favourite (or the next time its place answers), and made again when the original changes. Books already on the device are not copied. Removing a book from Favourites deletes its copy at once, so the only books copied are the current favourites; marking it again copies it afresh from its place. Settings › Offline › Keep Favourites on This Device (on by default) turns this off and deletes every copy. A favourite opens from its own place whenever that answers within 3 seconds, and from the copy otherwise (a poor connection could take ten seconds to fail; 15 Dec 2026), and from the copy at once when the book is only in iCloud and would have to download; the check carries on in the background to update the cover. Reading positions and bookmarks follow the book's contents, so both open at the same place. Opening a copy does not add it to Recent Books. The copies are excluded from iCloud backup, as they can be made again.

**One book, without making it a favourite (9 Dec 2026).** A recent book kept somewhere other than this device has Keep on This Device (the Mac: Keep on This Mac) in its cover's menu, in Recent Books and in a folder. It is copied in the same way to the same place (`offline/<recent id>/<file name>`), and the list of kept books is one more list beside Favourites (`kept.json`: bookmarks, names). Remove Copy from This Device deletes the copy; so does removing the book from Recent Books, and a kept book is never dropped from Recent Books for being old. The setting above covers these too: off deletes every copy. (`Shared/KeptBooks.swift`, `OfflineCopies`.)

**Seeing what is on the device (26 Dec 2026).** A cover whose book has a copy here, kept or a copied favourite, has a small arrow in a filled circle at its foot (in folders, Recent Books, Favourites and Home), the mark Music and Podcasts give downloads. Recent Books and Favourites have a filter button: All Books, or On This Device, which shows the books that can be read without a connection (stored on the device, or with a copy here; `OfflineCopies.canBeReadOffline`). The filter is not saved, so the shelves always open showing everything.

## Diagnostics (iOS)

At the reader's request (22 Nov 2026), the iOS app keeps a record of how it has been running, to share from Settings > Share Diagnostics… when reporting a problem:

```
~/Library/Application Support/Platen Reader/Diagnostics/Diagnostics.txt
```

It is plain text, one timestamped line per log entry at info level and above: a line at each launch naming the app's version, the iOS version and the device's model code (never the name its owner gave it), how long books took to open, moments the app was too busy to answer a tap, and errors. It is not per-book data: book titles, file names and searches are written as `<name>`, and a book is described only by its kind and size. It is kept to about 512 KB, the oldest lines dropped first. Nothing sends it anywhere; it leaves the device only through the share sheet. Sharing makes a copy in the app's temporary folder, named for the date and time it was made (`Platen Reader Diagnostics 2026-11-22 at 10.41.14.txt`).

## Read aloud

Read aloud keeps one thing per book, the sentence it read last (`readAloudPlace`, above). Its settings are global, like every other setting: an Apple voice chosen in Settings (`readAloudAppleVoice`; none means the best installed for each book's language), the speed (`readAloudSpeed`), and a flag per language once the note about better Apple voices has been shown (`readAloudVoiceNoteShown.<language>`). (`readAloudChoice` and `readAloudKokoroVoice` belong to the parked natural voice and are not set while it is parked.) See `docs/read-aloud.md`.

Portability between apps is not a goal. The format is documented so people can inspect, back up or delete their own data.
