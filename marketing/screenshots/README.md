# App Store screenshots

One command makes the iOS App Store screenshots from the app itself:

```sh
marketing/screenshots/build.sh                 # build, capture, compose (about 10 minutes)
marketing/screenshots/build.sh --compose-only  # captions and frames only (half a minute)
```

The results are in `build/final/<en-GB|en-US>/<iphone|ipad>/` at App Store Connect's sizes (1320 × 2868 for the 6.9-inch iPhone, 2064 × 2752 for the 13-inch iPad), without transparency, and side by side in `build/contact-sheet.html`. `build/` is not committed.

## How it works

1. **Capture** (`capture.py`). Two simulators of its own, "Platen Screenshots iPhone" and "Platen Screenshots iPad" (made if missing, erased at every run, shut down at the end; the simulators used day to day are never touched). The sample books are copied into the app as the folders in `library.json`, and read aloud's natural voice from `build/kokoro-pack` (`scripts/make-kokoro-pack.py`), so nothing is downloaded. Each scene is set up through the Debug build's own hooks (`PlatenReader iOS/Sources/DebugHooks.swift`): `PLATEN_FOLDER_PATH`, `PLATEN_ADD_FAVOURITES`, `PLATEN_OPEN_PATH` and the `PLATEN_STEPS` steps for theme, layout, turning sideways, ambient light, the controls and read aloud. The script waits for the app's `@shot:ready` picture and then saves the whole screen with `simctl`, status bar included (9:41, full signal and battery).
   - On the iPad, the installed copy is marked full screen (`UIRequiresFullScreen`), as iPadOS lets only a full-screen app turn itself sideways; the window's resize handle is painted over. Neither changes how Platen looks.
2. **Compose** (`compose.py`, `render.swift`). Each picture is an HTML page (caption, framed screenshot, background from `palette.json`) drawn by WebKit and saved at the exact size. The captions are set in IBM Plex Sans, as the website's headings are (`fonts/`, from github.com/IBM/plex, SIL Open Font License: `fonts/OFL.txt`).

## Scenes

Each folder in `scenes/` is one screenshot, in order. Its `scene.md` has one `key: value` per line:

| Key | Meaning |
|---|---|
| `headline`, `subheading` | The caption (en-GB). `subheading_ipad`, `headline_en_US`, `subheading_en_US` (and `…_ipad_en_US`) override it for a device or the US storefront. The set uses headings only (30 Nov 2026): leave `subheading` out and the header is shorter, giving the screenshot more room |
| `show` | `home`, `book` or `none` (a card with the icon and caption only) |
| `favourites` | (`home`) books marked as favourites, the first shown first, separated by `\|` |
| `book` | (`book`) the book, as `<folder>/<file>` from `library.json` |
| `location` | A fraction of the book (`0.3`), or `page N` for a PDF |
| `theme` | `light`, `sepia`, `dark` or `black` |
| `orientation` | `portrait` or `landscape` |
| `before` | `portrait`: also a picture of the page upright, just before turning sideways; the card then shows both |
| `layout`, `ambient`, `controls`, `readaloud` | `one`/`two`/`scroll`, `on`/`off`, `show`/`hide`, `on`/`off` |
| `listen` | With read aloud: how many 1.5-second steps to let it read first |
| `background` | Overrides the palette's top colour |

## Which books may be shown

The screenshots are seen worldwide, so a book shown open must be public domain everywhere or licensed for it; see `credits.md`. `library.json` lists only books that may appear, and the sample library itself (`marketing/sample-library`) is not committed.

## Still to add

- **Device frames:** a drawn frame stands in for Apple's. If you prefer Apple's own, download from Apple Design Resources (Product Bezels) the iPhone 17 Pro Max (or newer) portrait PNG and the iPad Pro 13-inch (M5 or M4) portrait and landscape PNGs into `bezels/`.

## Mac

The Mac App Store set (16:10, 2880 × 1800) comes from the Mac app's own
windows: `python3 mac-capture.py` (scenes in `mac-scenes/`, captured through
`scripts/run-debug.sh` in a 1280 × 800 window, with the books in a
temporary `~/Books`), then `python3 compose.py --mac`, which writes
`build/final/<en-GB|en-US>/mac/` and `build/mac-contact-sheet.html`. See
docs/mac-app-store.md.

## Header and search results picture

`python3 make-header.py` (after `capture.py --device iphone --scenes header-scenes`) makes the product page header for iOS and iPadOS 27 in both sizes App Store Connect takes, flat RGB: `build/header/universal.png` (5244 × 2950, 16:9: the product page header and search results) and `header-21x9.png` (3840 × 1646: the header only). Each shows the icon, "Platen Reader" and a phrase ("Listen to your books like an audiobook. No tracking, always free.") on warm charcoal, beside an iPhone reading Zoe and Zephy.

An iPhone shows only the middle of the picture. The first header (an iPad and the words across nearly the whole width) came out cut at both sides, so everything now sits in a block centred on Apple's art safe area (universal: 1402 × 962 at 1921, 660; 21:9: 1646 × 661 at 1097, 493) and well inside what an iPhone shows (measured: about the middle 4000 px of the universal picture). `preview-<name>.png` shows roughly the iPhone's view, with Apple's safe area outlined in red. Check it with App Store Connect's own Preview too.

## App preview video

`record-preview.py` makes the video shown before the screenshots (15 to 30 s; 886 × 1920 for the large iPhones; 30 fps H.264 at about 11 Mbit/s, with stereo AAC sound): Home, a tap on Classics, a tap on Jane Eyre, a tap that shows the controls, a tap on the speaker, a tap that hides the controls, then read aloud underlining the words as it goes, heard in the natural voice. There are no marks where the taps were: most viewers would not know what they meant. In three stages:

1. `record-preview.py prepare` sets up our own iPhone simulator with Home as on the "No library to maintain" screenshot, Jane Eyre a third of the way in (so it opens on a page of text), and the app started on Home with the natural voice chosen. It starts with `PLATEN_KEEP_CONTROLS=1` and no `PLATEN_STEPS` (steps run again in every book opened in that launch, and the controls' 4 s timeout is shorter than a scripted tap takes), muted (`PLATEN_MUTE_READ_ALOUD`), and with `PLATEN_SAVE_READ_ALOUD` writing what the voice says to `tmp/voice.caf` in the app's container: the Simulator's screen recording takes no sound.
2. `record-preview.py record`, or `xcrun simctl io <udid> recordVideo --codec=h264 build/preview/raw.mov`, while the taps are made one after another (each waiting for the one before: a tap made while the book is still opening is dropped).
3. Write `build/preview/plan.json`: the stretches of the recording to keep (the waits cut short), and the pieces of the voice file to use, each with the moment in the recording its first word is underlined. The Simulator makes speech far more slowly than a phone, so it can wait seconds between sentences with the last word underlined: cut that wait from the picture and the sound alike. Find the moments with a strip of frames of the page's top lines (`ffmpeg … -vf fps=5,crop=…,tile=…`) and the voice's pauses with `silencedetect`. Then `record-preview.py edit` writes `build/preview/preview.mp4`.
