# Platen Reader

A free, open source ebook viewer for macOS and iOS that behaves like Preview: double-click a book and you are reading it within a second. There is no library, no import step and no account. It reads EPUB 2 and 3 (reflowable and fixed layout, with MathML), KEPUB, MOBI and AZW3, all DRM-free, plain text, and PDF.

Platen sends nothing about you anywhere and makes no network requests, except that the direct-download Mac build checks for updates (Sparkle), which you can turn off. Read aloud runs on the device, with Apple's voices or an optional natural voice (a one-time download you agree to first) ([docs/read-aloud.md](docs/read-aloud.md)). Your place, bookmarks, highlights and notes can be kept in step between your devices through iCloud, if you choose; the system's iCloud service does that, and the app opens no connection of its own.

Platen is native Swift. Rendering uses [foliate-js](https://github.com/johnfactotum/foliate-js) inside WKWebView, and Swift handles everything about files, parsing and state.

## Building

You need Xcode 16 or later and macOS 14 or later.

1. Open `PlatenReader.xcodeproj` and run the **PlatenReader** scheme.
2. Use File > Open… to open a book, or generate test books with `python3 scripts/make-fixtures.py` and open one from `Fixtures/generated/`.

To run the core tests: `swift test --package-path PlatenCore`. To check the robustness corpus against a Debug build: `python3 scripts/make-fixtures.py && scripts/check-corpus.sh`.

## Status: M1 in progress

**Done in M0 (spike):**

- A document-based app with one window per book. Open Recent, tabs and window restoration come from the system.
- Books are read into memory in one read (up to 50 MB) or lazily through a file handle, then served to the web view through `platen://` with no extraction to disk.
- Paginated mode with automatic, one-page or two-page layout, plus continuous scroll. Fixed-layout books always paginate.
- Click zones, keys, trackpad swipe tracking, and the overlay with its slider and Aa popover.
- Reading position saved as a CFI and restored on open; themes following the system appearance; Settings.
- Robustness: malformed XHTML, path mismatches, font de-obfuscation, Zip64 and damaged zips, DRM and KFX messages. Book scripts and remote loads are blocked.

**Done so far in M1:**

- **Contents panel (⌘T)** with Contents, Bookmarks, Highlights and Search tabs. The current chapter is highlighted. Books with no table of contents get one built from their headings.
- **Bookmarks:** ⌘D, a click in a page's top-right corner, or the context menu. A red ribbon marks the page and a faint outline appears on hover. Each page of a two-page spread has its own corner, and fixed-layout pages work too. Bookmarks are listed with chapter, printed page and first line.
- **Find in book (⌘F, ⌘G, ⇧⌘G, ⌘E):** results are grouped by chapter with the match in context, and matches are highlighted on the page until the panel closes.
- **Read aloud:** the speaker button reads the book, underlining each word as it is spoken, in Apple's voices or the natural voice. Speeds from 0.75× to 3× (long press the speaker), a sleep timer (15, 30, 45 minutes, an hour, or the end of the chapter), and carrying on from where it stopped. Books and PDFs.
- **Ambient light (Aa):** the background round a page takes the colours of the page's pictures, as an Ambilight television lights the wall behind it. Pictures only: coloured text never tints it.
- **Mathematics:** MathML is drawn by WebKit; formulas that books write in forms it will not draw (a namespace declared under a prefix, or `m:math`) are put right as the chapter loads.
- **Highlights and notes:** select words, then Highlight (⌃⌘H) or Add Note… (⌃⌘N), from the context menu or the Edit menu (on iOS, the menu over the selection). Four colours or an underline; a click on a highlight changes it, edits its note or removes it. The Highlights tab lists them all, and Export… saves them as Markdown. Books that flow and PDFs (not fixed-layout books). A PDF's highlights are kept beside its bookmarks, never written into the file. Bookmarks, highlights and notes are kept in step between your devices through iCloud, with your place in each book (Settings › Sync with iCloud; docs/per-book-data.md).
- **Back button:** "Back to p. 87" or "Back to Chapter 3" after any jump (contents, link, bookmark, search, slider), kept until the reader turns a page. Also ⌘[.
- **Copy with Citation (⇧⌘C):** the quote, then author, *title*, chapter and printed page, as plain and rich text. Share Selection…; context-menu items (Copy with Citation, Search Book for "…", Bookmark This Page, Show Contents), with browser-only items removed.
- **Click-zone explainer** on the first five opens, flashed on the first three mode switches, and from Help > Show Reading Controls.
- The slider shows the chapter name while dragging. "N pages left in chapter" and a rough time left in the chapter ("12 min left in chapter"; books, not PDFs) are optional, in Settings > General.
- Page turns animate in 180 ms. KEPUB column wrappers are neutralised.
- **Plain text (.txt)** is shown as a book: hard-wrapped lines are joined into paragraphs (poetry and lists keep their line breaks), "Chapter 1"-style headings become Contents, and Gutenberg headers give the title and author. It is set in Iowan Old Style unless you choose a font.
- **Trackpad swipes** are read natively (finger phases, momentum ignored): the page follows the fingers, a flick or a drag past halfway turns one page, and anything less springs back. A mouse wheel turns one page per notch.
- **Page numbers** centred under each page (one per page in a two-page spread). They are screen pages and move with the text.
- **Page-turn animation** (Settings > General: Page Curl, Slide or None; trackpad swipes always slide), drawn natively from before-and-after snapshots. With two pages the leaf bends like paper (a chain of hinged strips), is shaded by its angle and casts a shadow on the pages beneath.
- **No blank pages between chapters:** the old page stays on screen until the next chapter is laid out (a small foliate-js patch).
- **Readable colours:** publisher text colours with too little contrast against the theme are replaced by the theme's text colour.
- **Pictures:** click one to zoom it to fill the window; right-click for Copy Image, Save Image… and Share….
- **Publisher sizes in px, pt or keywords** are rewritten to rem so the text size setting works on every book. Over-wide tables and blocks are kept inside the page.
- The title bar floats over the page, so showing the controls no longer re-flows the text. The controls stay up while the Aa popover is open. C shows and hides them.
- One **Appearance** setting: Automatic, Light, Sepia, Dark or Black (for OLED screens).
- One **Layout** setting: One Page (⌘1), Two Pages (⌘2) or Scroll (⌘3). Layout and line width have their own popover in the controls; Aa holds text and appearance.
- Contents, bookmarks and search open in a popover from the Contents button. A bookmark button sits in the controls.
- A Home window, as on iOS: a sidebar of Home (your folders, then favourites), Favourites and Recent Books, with your folders under them; folders as grids of covers with search and filters; File › Open Folder… and Window › Home. Before anything is opened it is the welcome, with Open Book… and Choose Folder…; one running copy of the app; ⌘W closes the front window whatever has focus.
- The click-zone explainer shows for the first five books opened. A note explains when Two Pages shows one page because the window is narrow.
- `scripts/check-corpus.sh` opens every fixture and checks the result (every fixture passes); `scripts/check-corpus-ios.sh` does the same in the iOS Simulator. CI runs it on every pull request, along with the core unit and timing tests, unit tests of the code the two apps share (`PlatenReaderTests`), both app builds, and UI tests (`PlatenReaderUITests`: opening a book, turning pages, one versus two pages, and a bookmark and position surviving reopening). UI tests use a throwaway settings and positions folder (`PLATEN_TEST_HOME`), never your own.

Measured here with a Release build and a 2 MB novel (`scripts/measure-performance.py`), against the spec's targets: cold launch plus open, median 780 ms (under 1 s); warm open, 158 ms (under 400 ms); memory with the book open, 111 MB including WebKit (under 250 MB); re-layout after a window resize, 33–90 ms (under 150 ms; Debug build's `@resize:` step). Page-turn smoothness (needs Instruments) and opening from an SMB share are not yet measured.

**PDF (brought into the launch scope):** PDFs open in the same window and overlay, drawn by PDFKit, on the Mac and iOS. The outline is the Contents; bookmarks, search and Back work by page; the last page and zoom are remembered; text controls are hidden. On the Mac the Layout setting picks single page, two-up or continuous; pages are shown whole, fitted to the window. On iPhone and iPad, portrait shows one page and landscape two touching pages, paired from the page you rotate on.

## Not yet done

- **VoiceOver:** each page is read aloud as it turns (R repeats it), controls are named, and VoiceOver's own scrolling settles on whole pages. On iOS the page is one element holding the text on screen, and Read All turns the page and reads on (the page's "causes page turn" trait). Needs a pass by hand on a device; Read All on the Mac still runs on past the page without turning it.
- **Formats and sources:** MOBI and AZW3 with real DRM-free samples; SMB and iCloud-offloaded opens; the real-world corpus (Standard Ebooks, Gutenberg, the W3C EPUB 3 tests).
- **Reading:** check that scroll mode runs on across chapter boundaries; a regression pass on Standard Ebooks files (justification, `text-wrap: pretty`).
- **Failures:** done in the app (DRM guide link, Report This Book…, Help › Send Feedback… and Settings › Send Feedback… on iOS, which asks whether to attach the diagnostics file), with the website, the DRM guide (the support page's #drm section), the privacy policy and the support address in `Shared/AppLinks.swift` all real now (27 Nov 2026). The emails themselves need checking by hand with a mail account set up.
- **UI:** top-edge reveal in full screen; a font picker listing all installed fonts. Liquid Glass for the Mac's control bar is switched on (macOS 26 and later; the material before) but still to be checked by eye on screen, as snapshots cannot draw glass.
- **The platen press and the ribbon** (docs/platen-press.md): to be seen on devices (light, dark, tall and wide covers; frames on an older iPhone and a large Mac window; Reduce Motion; the Mac's press has only been checked by its log, as snapshots cannot draw it); the ribbon's look to iterate on; the optional focus-follows-the-landing-edge shader.
- **Testing:** page-turn smoothness in Instruments (no dropped frames during swipes); opening from an SMB share; UI tests for iOS.
- **Releasing:** Sparkle is set up (docs/updates.md); the first full release will be the first to update from, once its `appcast.xml` is uploaded to the website. Then a Homebrew cask (after the first notarised release).
- **After launch:** a second source for read aloud's voice download (Cloudflare R2, Backblaze B2 or similar), tried when GitHub fails, checked against the same SHA-256 (docs/read-aloud.md, "Hosting the voice").
- **Manual steps:** after each release, uploading `appcast.xml` to the website (docs/updates.md, "Each release").

## In progress: iOS, iPadOS and the App Store (M3)

The iOS and iPadOS app ships on the App Store at launch, alongside the direct-download Mac app; the Mac App Store build joins the same listing later. The decisions (opening books in place, touch controls, layout, settings, test devices, what is still needed for submission) are in the spec, under "iOS and iPadOS (M3)"; the implementation plan is in [docs/m3-ios-plan.md](docs/m3-ios-plan.md).

Phases 1 and 2 are done (the shared reader session; the two apps now run the same book logic), with much of the overlay, page turns and settings from later phases: the **PlatenReader iOS** scheme builds an iPhone and iPad app whose home screen reopens the last book, or shows the chosen folder as a grid of covers (the welcome, with "Open Book…" and "Choose Folder…", until a folder is chosen). It opens books in place, turns pages on side taps and remembers the position, using the same core, web shell, scheme handler and content blocking as the Mac. Run it from Xcode on a Simulator, or with `scripts/run-ios-debug.sh <book>`. To run it on your own iPhone or iPad, choose your team under Signing & Capabilities first.

## Releasing

Push a version tag (for example `git tag v1.0.5 && git push origin v1.0.5`) and `.github/workflows/release.yml` builds, signs, notarises and staples the app, puts it in a disk image beside an Applications shortcut (`scripts/make-dmg.sh`), signs, notarises and staples the image too, then publishes `Platen-Reader-<version>.dmg` and its SHA-256 on GitHub releases. A full release also gets an identical copy named `Platen-Reader.dmg` (and its SHA-256), so the website's download link, `https://github.com/shahidhussain/platen-reader/releases/latest/download/Platen-Reader.dmg`, never needs changing; pre-releases do not get one, and GitHub's "latest" skips them. The version shown in the app comes from the tag. A tag with a suffix, such as `v1.0.5-rc1`, makes a pre-release for testing the download (the app inside shows 1.0.5). To look at the image locally, unsigned: `scripts/make-dmg.sh "<path to Platen Reader.app>" test.dmg`. The workflow needs six repository secrets, listed at the top of that file: the Developer ID Application certificate (.p12, base64) and its password, the team ID, and an App Store Connect API key (.p8, base64) with its key ID and issuer ID.

## Licence

[Mozilla Public License 2.0](LICENSE). foliate-js is MIT-licensed; see `PlatenReader/Web/foliate/LICENSE`.
