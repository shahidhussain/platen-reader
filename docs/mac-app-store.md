# The Mac App Store build

Platen Reader on the Mac comes from the **Mac App Store**, on the same App
Store listing as the iPhone and iPad app (one bundle ID: universal purchase).
It is sandboxed, as every Mac App Store app must be, and updated by the
store. Until 12 Dec 2026 there was also a notarised DMG on GitHub, updated by
Sparkle; it was dropped then (docs/updates.md says how its readers are told).

## How the store build is made

The Mac target's **Release** configuration is the store build, so Xcode's
Product › Archive makes it, as for iOS:

- the **App Sandbox**, with only what Platen needs
  (`PlatenReader/PlatenReader.entitlements`): books and folders the reader
  opens, read and write (a picture can be saved where they choose);
  security-scoped bookmarks, so Home's folders, Recent Books and Favourites
  survive a restart; network access, used only for the natural voice's
  one-time download, which the reader agrees to first; and iCloud key-value
  storage, for what is shared with the reader's other devices;
- signed **"Apple Development"** with your team (`DEVELOPMENT_TEAM` in
  `Config/Local.xcconfig`), so Xcode can make the store profile itself;
- the **"Unsign Resource Bundles (App Store)"** build phase takes the
  packages' resource bundles' own signatures off before the app is signed
  (App Store Connect rejected an upload for one, ITMS-90284; the phase says
  why).

Debug builds are none of these: signed ad hoc and not sandboxed, so the
debug scripts can keep the app's data in a throwaway `PLATEN_TEST_HOME`.
Check anything that touches files or folders in a Release build too.

CI builds the Release app on every pull request and checks the entitlements
it is signed with are sandboxed ("Build the Mac App Store app" in
`.github/workflows/ci.yml`). It builds unsigned: CI has no team, and the
iCloud entitlement cannot be signed without one.

### Checked under the sandbox (2 Dec 2026)

With a test copy under its own bundle ID (`org.platenreader.PlatenReader.sandboxtest`),
so the reader's own data was never touched:

- An EPUB and a PDF opened from Finder, pages turned, Contents, Settings and
  Home all worked.
- **Choosing the default app:** a sandboxed app cannot change which app opens
  a type of file (`NSWorkspace.setDefaultApplication(at:toOpen:)` fails
  there; Apple DTS, developer forums thread 731555). As the spec planned, the
  File Types tab then shows each type's current default and explains Finder's
  Get Info › Open with › Change All. It reads the defaults again whenever the
  app comes to the front, so a change made in Finder shows.
- **Moving a download user's data in:** `PlatenReader/Sources/container-migration.plist`
  tells macOS, the first time the sandboxed app runs, to move
  `~/Library/Application Support/Platen Reader` (places, bookmarks, Home's
  lists, offline copies, the natural voice) and the settings
  (`~/Library/Preferences/org.platenreader.PlatenReader.plist`) into the
  app's container. Tested with a dummy folder and a test preferences file:
  both moved. macOS only *moves* (it offers no copy), so a download copy
  run again afterwards on the same Mac starts afresh.

### Not yet checked

- Books on a network share (SMB) and in iCloud Drive, opened in the
  sandboxed app (`com.apple.security.files.user-selected.read-write` should
  cover both, as they are opened through Finder or the open panel).
- Bookmarks made by the download (not sandboxed) resolving in the store app
  after the move: they are made security-scoped for this, but only a real
  upgrade on a Mac with the download's data shows it. If any fail, those
  folders or books need choosing again once.
- Window restoration and File › Open Recent across a restart.

## Mac screenshots

16:10 at 2880 × 1800, captioned like the iPhone set, from the Mac app itself:

```sh
python3 marketing/screenshots/mac-capture.py   # build the Debug app, capture (about 2 minutes)
python3 marketing/screenshots/compose.py --mac # captions → build/final/<en-GB|en-US>/mac/
```

The scenes are in `marketing/screenshots/mac-scenes/`, in the same form as the
iPhone ones; `mac-capture.py` says what each key means.

## Uploading: step by step

### Once, in Xcode

1. Xcode › Settings › Accounts: your Apple account is signed in (it is, for
   the iOS uploads). Nothing else: Xcode makes the Mac signing certificate,
   the Mac Installer Distribution certificate and the Mac App Store profile
   itself.

### Each release

1. Make sure `Config/Local.xcconfig` has your team ID, with no condition:
   `DEVELOPMENT_TEAM = <team ID>` (an older `DEVELOPMENT_TEAM[sdk=iphone*]`
   line covers iOS only).
2. In Xcode, choose the **PlatenReader** scheme and **Any Mac** as the
   destination, then **Product › Archive**. (Or, without Xcode,
   `scripts/archive-mac-app-store.sh`, which also checks the archive is
   sandboxed.) Before archiving, raise `CURRENT_PROJECT_VERSION` in
   `Config/Shared.xcconfig` above the last upload's build number: Xcode's
   "Manage Version and Build Number" did not do it for the Mac.
3. The Organizer opens on the archive: **Distribute App** › **App Store
   Connect** › **Distribute**. It takes a few
   minutes, then App Store Connect processes the build (up to an hour; an
   email says when).

### Once, in App Store Connect (the first Mac release)

1. **Apps › Platen Reader**. In the sidebar, next to iOS, click **+** (Add
   Platform) and choose **macOS**. This adds a macOS version to the same
   listing.
2. Under **macOS App**, the new version (its number must match the build's
   version, such as 1.0.41):
   - **Screenshots:** drag in the five from
     `marketing/screenshots/build/final/en-GB/mac/` (in order, 01 to 05).
     If the listing has an English (US) localisation, switch to it and use
     `…/en-US/mac/`.
   - **Promotional text, description, keywords, support URL, marketing URL:**
     copy from the iOS version (the text applies to the Mac too, apart from
     anything about tapping: say "click" or leave it out).
   - **Build:** choose the uploaded build once it has processed.
   - **Copyright:** as on iOS.
3. **App Review Information** › Notes, something like:
   > Platen Reader opens EPUB, PDF and other ebooks the user chooses, in place.
   > It makes no network connections except one, optional and asked for in a
   > dialog: a one-time download of a natural reading voice (about 100 MB,
   > from the project's GitHub releases) for the Read Aloud feature. That is
   > why it has the outgoing network entitlement. No account, no tracking.
   > To try it: open any EPUB or PDF (File › Open), press Space or the arrow
   > keys to turn pages, and choose Read Aloud (⌘R).
4. **App Privacy**, **Age Rating**, **Category** (Books) and **Pricing**
   (free) are shared with iOS: nothing to do. In **Pricing and
   Availability**, the iPhone and iPad app's availability on Apple silicon
   Macs is already off; the Mac app takes its place.
5. **Add for Review**, then **Submit**. Choose whether to release it by hand
   or as soon as it is approved.

### What a reader sees

- New readers: install from the store; nothing else.
- Readers moving from the old download: its last update window tells them
  (docs/updates.md). On first opening the store copy, their places,
  bookmarks, Home's lists, voice and settings move in (see above). They can
  then delete the download copy. Both copies share one bundle ID, so keep
  only one installed: Finder may open books in either.
