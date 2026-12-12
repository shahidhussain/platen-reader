# Updates, and the end of the Mac download

Both apps update through the App Store. Until 12 Dec 2026 the Mac app also
came as a notarised DMG from GitHub releases, which updated itself with
Sparkle; that build was dropped on 12 Dec 2026 (version 1.0.61), and the Mac
app now comes only from the Mac App Store, on the same listing as the iPhone
and iPad app (docs/mac-app-store.md). Sparkle, its appcast, the release
workflow and the DMG script were removed from the repository then; git
history has them (the last commit with them is the merge of PR #90).

## Telling people with the download

Copies of the DMG (the last was 1.0.31, build 16) still check the appcast at
`https://shahidhussain.com/projects/platen-reader/appcast.xml` about once a
day. Replace that file with the one below, once, and each of them shows
Sparkle's update window once, saying the app has moved, with a button that
opens the Platen Reader page (which should then point to the Mac App Store).
Nothing is downloaded: it is an *informational* update (Sparkle's
`sparkle:informationalUpdate`), so it needs no signature and no disk image.
Its build number (1000) is higher than any download's, so every copy sees it.

```xml
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Platen Reader</title>
    <item>
      <title>Platen Reader is now on the Mac App Store</title>
      <pubDate>Sat, 12 Dec 2026 12:00:00 +0000</pubDate>
      <sparkle:version>1000</sparkle:version>
      <sparkle:shortVersionString>1.0.61</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:informationalUpdate></sparkle:informationalUpdate>
      <link>https://shahidhussain.com/projects/platen-reader/</link>
      <description><![CDATA[
        <p>Platen Reader for the Mac now comes from the Mac App Store, free as
        before, and is updated there. This copy will not be updated again.</p>
        <p>Install it from the App Store and open it once: your folders,
        Recent Books, Favourites, bookmarks and settings move into it by
        themselves. Then this copy can go in the Bin.</p>
      ]]></description>
    </item>
  </channel>
</rss>
```

Leave the file there: a copy started months from now still finds it.

## What moves across

The first time the App Store app runs, macOS moves the download's data into
the app's sandbox container (`PlatenReader/Sources/container-migration.plist`:
`~/Library/Application Support/Platen Reader` and the settings). macOS only
moves, so a download copy opened again afterwards on the same Mac starts
afresh. Bookmarks to folders and books were made security-scoped for this;
any that do not resolve need choosing again once (docs/mac-app-store.md,
"Not yet checked").
