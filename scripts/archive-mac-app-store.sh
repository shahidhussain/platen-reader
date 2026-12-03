#!/bin/sh
# Archives the Mac App Store build of Platen Reader, ready to upload.
#
#   scripts/archive-mac-app-store.sh
#
# It builds the Mac target in Release with Config/MacAppStore.xcconfig laid
# over it (the App Sandbox, no Sparkle; that file says why), signed with your
# own team, and puts the archive where Xcode's Organizer (Window ›
# Organizer) lists it. Upload it from there: select it, Distribute App, App
# Store Connect. docs/mac-app-store.md has the whole way to the store.
#
# Needs: your team ID in Config/Local.xcconfig (Shared.xcconfig says how),
# and your Apple account signed in to Xcode (Settings › Accounts), so Xcode
# can make the signing certificate and the Mac App Store profile itself.
#
# The build number is the number of commits on the branch, which only goes
# up (Shared.xcconfig, "The build number"), so each upload is higher than
# the last. Before it finishes it checks the archive: sandboxed, and no
# Sparkle anywhere in it.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

# The line may be DEVELOPMENT_TEAM[sdk=iphone*] = ABCDE12345 (the iOS one,
# whose condition has an "=" of its own), so the ID is what follows the last "=".
team=$(sed -n 's/^DEVELOPMENT_TEAM.*=[[:space:]]*\([A-Z0-9]\{10\}\)[[:space:]]*$/\1/p' Config/Local.xcconfig 2>/dev/null | head -1)
if [ -z "$team" ]; then
    echo "No team ID found: add your team ID to Config/Local.xcconfig (see Config/Shared.xcconfig)." >&2
    exit 1
fi
build=$(git rev-list --count HEAD)
version=$(sed -n 's/^MARKETING_VERSION = //p' Config/Shared.xcconfig)
archive="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)/Platen Reader $version ($build) Mac App Store.xcarchive"

echo "Archiving Platen Reader $version ($build) for the Mac App Store…"
xcodebuild archive -project PlatenReader.xcodeproj -scheme PlatenReader -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath build/DerivedData-MacAppStore \
    -xcconfig Config/MacAppStore.xcconfig -archivePath "$archive" -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
    CURRENT_PROJECT_VERSION="$build" | grep -E "error:|warning: .*(sign|entitle|profile)|ARCHIVE (SUCCEEDED|FAILED)" || true

app="$archive/Products/Applications/Platen Reader.app"
[ -d "$app" ] || { echo "The archive was not made: run again without the grep above to see why." >&2; exit 1; }

# The checks App Review would otherwise fail it on.
problems=0
codesign -d --entitlements - "$app" 2>/dev/null | grep -q "com.apple.security.app-sandbox" \
    || { echo "Not sandboxed." >&2; problems=1; }
if [ -e "$app/Contents/Frameworks/Sparkle.framework" ]; then echo "Sparkle.framework is in the app." >&2; problems=1; fi
if otool -L "$app/Contents/MacOS/Platen Reader" | grep -qi sparkle; then echo "The app still links Sparkle." >&2; problems=1; fi
# A bundle in Resources keeps whatever signature it was archived with, as
# Xcode does not re-sign it for the store (ITMS-90284), so none may have one
# (Config/MacAppStore.xcconfig, CODE_SIGNING_ALLOWED).
for bundle in "$app"/Contents/Resources/*.bundle; do
    [ -e "$bundle" ] || continue
    if codesign -d "$bundle" >/dev/null 2>&1; then echo "$(basename "$bundle") is signed on its own." >&2; problems=1; fi
done
codesign --verify --deep --strict "$app" || { echo "The app's signature does not verify." >&2; problems=1; }
[ "$problems" = 0 ] || exit 1

echo "Archived, sandboxed, no Sparkle:"
echo "  $archive"
echo "Next: Xcode › Window › Organizer › this archive › Distribute App › App Store Connect."
