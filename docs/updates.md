# Updates for the Mac download (Sparkle)

The direct-download Mac app updates itself with
[Sparkle](https://sparkle-project.org) (MIT). App Store builds (iOS now, the
Mac App Store build later) update through the store and contain no Sparkle
code. Spec: "Decisions made", Updates.

## How it works

- `PlatenReader/Sources/Updates.swift` starts Sparkle's standard updater at
  launch, in Release builds only, and never in automated runs
  (`PLATEN_TEST_HOME`). It adds **Platen Reader › Check for Updates…** and,
  in **Settings › Advanced**, *Check for updates automatically* (on by
  default) with a *Check Now* button.
- About once a day it reads the **appcast** at
  `https://shahidhussain.com/projects/platen-reader/appcast.xml`
  (`SUFeedURL` in `PlatenReader/Info.plist`). That address is permanent:
  every copy ever shipped looks there, so it must never move.
- The appcast names the latest version and its disk image on GitHub
  releases. Sparkle downloads it, checks its EdDSA signature against
  `SUPublicEDKey` (Info.plist), and offers to install and restart.
- It names no release notes, so Sparkle's dialog is the compact one (the
  versions and the buttons). With a notes link it showed the GitHub release
  page in a web view inside the dialog, loading GitHub as it did (28 Nov
  2026).
- Nothing about the Mac is sent (`SUEnableSystemProfiling` is off). The check
  is the agreed network exception (CLAUDE.md).
- Version numbers: Sparkle compares `CFBundleVersion`, which the release
  workflow sets to its run number, so each release is higher than the last.

It is all in place since 28 Nov 2026 (version 1.0.13). The first release
after that is the first that can be updated from; copies before it have no
updater.

## Setting up (once)

1. **Add the package** (done 28 Nov 2026: Sparkle 2.10.1, Mac target only).
   In Xcode: File › Add Package Dependencies…,
   `https://github.com/sparkle-project/Sparkle`, *Up to Next Major Version*
   from 2.6.0, the **Sparkle** library on the **PlatenReader** (Mac) target
   only. The release workflow signs Sparkle's helpers again with the
   Developer ID before notarising (as Sparkle asks of builds made outside
   Xcode's Archive).
2. **Make the signing keys** (done 28 Nov 2026; the public key is in
   Info.plist). Sparkle's tool comes with the package:

   ```sh
   GENKEYS=$(find ~/Library/Developer/Xcode/DerivedData build/DerivedData -path '*artifacts/sparkle/Sparkle/bin/generate_keys' 2>/dev/null | head -1)
   "$GENKEYS"
   ```

   It keeps the private key in your login keychain and prints the
   **public** key. The public key is not secret: it goes into Info.plist
   (`SUPublicEDKey`).
3. **Back up the private key** and give it to the release workflow (done
   28 Nov 2026: the secret is set, and a copy is in the password manager):

   ```sh
   "$GENKEYS" -x sparkle_private.key
   gh secret set SPARKLE_ED_PRIVATE_KEY < sparkle_private.key
   ```

   Keep a copy somewhere safe (a password manager), then delete the file.
   If the private key is lost, no copy already installed can ever be
   updated again.

## Each release

1. Push a version tag (README, "Releasing"). The workflow builds, notarises
   and staples the app and the disk image, signs the image for Sparkle, and
   attaches `appcast.xml` to the GitHub release. A full release (no suffix)
   also carries `Platen-Reader.dmg`, a byte-identical copy of
   `Platen-Reader-<version>.dmg` (with its own `.sha256`), so the website
   links to one address that never changes:
   `https://github.com/shahidhussain/platen-reader/releases/latest/download/Platen-Reader.dmg`
   (GitHub's "latest" skips pre-releases). The appcast still names the
   versioned file.
2. Download that `appcast.xml` and upload it to
   `shahidhussain.com/projects/platen-reader/appcast.xml`, replacing the
   old one. Until it is uploaded, nobody is offered the new version.

A tag with a suffix (`v1.0.11-rc1`) makes a pre-release, with an appcast of
its own attached like any other. Nothing is offered to anyone unless that
appcast is uploaded, so it is there only for testing updates.

## Testing an update before a release

Sparkle compares build numbers (the workflow's run number), so a later
candidate is newer than an earlier one even with the same version.

1. Push `v<version>-rc1`, then install that disk image.
2. Push `v<version>-rc2`, and upload rc2's `appcast.xml` to the website.
3. In rc1, choose **Platen Reader › Check for Updates…**: it should offer
   rc2, download it, check its signature, and restart into it (the About
   window then shows rc2's build number).
4. Before the real release goes out, its own appcast replaces rc2's, so no
   copy is ever pointed at a test build afterwards. (Until the first real
   release only test candidates look at the appcast, so testing against
   the real address affects nobody.)

## iCloud (reading position across devices)

The reading position is shared between the reader's devices through iCloud
key-value storage (docs/per-book-data.md, "Cross-device position"). iCloud
is a restricted entitlement: a Developer ID app may use it (Apple's
"Supported capabilities (macOS)" table allows iCloud key-value storage for
Developer ID), but only with a Developer ID provisioning profile inside the
app that allows it. Without one, macOS refuses to open an app claiming it.
So `release.yml` adds the entitlement and the profile together, and only
when the `DEVELOPER_ID_PROFILE_BASE64` secret is set; without it the build
is exactly as before and simply does not sync.

Setting it up, once:

1. In Certificates, Identifiers & Profiles › Identifiers, open the App ID
   `org.platenreader.PlatenReader` and turn on **iCloud** (key-value
   storage needs nothing more; no containers). The iOS and Mac App Store
   builds use the same App ID, so this is needed for them too (Xcode's
   automatic signing may do it when it next signs them).
2. Profiles › + › **Developer ID** (under Distribution), for that App ID and
   the Developer ID Application certificate the releases are signed with.
   Download it.
3. `base64 -i <profile>.provisionprofile | pbcopy`, and save it as the
   repository secret `DEVELOPER_ID_PROFILE_BASE64`.
4. Make a release candidate and check, on two devices signed in to the same
   iCloud account, that a place read on one is offered on the other.

The profile expires with the Developer ID certificate it names. Before then,
make a new profile with the new certificate and replace the secret: a copy
whose profile has expired may refuse to open, so a release made with the new
one must be out (and offered by Sparkle) before the old one expires.
Sparkle replaces the whole app on update, profile included, and checks the
update by its EdDSA signature and the same Developer ID team, so nothing else
changes.

