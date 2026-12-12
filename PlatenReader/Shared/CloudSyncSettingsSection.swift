import SwiftUI

/// Settings › Sync with iCloud, in both apps (iOS's settings sheet, the
/// Mac's Settings › Advanced): on unless turned off. One switch for all
/// that is shared between the reader's devices: the place in each book,
/// and its bookmarks, highlights and notes. Off, nothing is read from or
/// written to iCloud (CloudSync).
struct CloudSyncSettingsSection: View {
    @State private var isOn = CloudSync.shared.isEnabled

    var body: some View {
        Section {
            Toggle(isOn: $isOn) {
                Text("Sync with iCloud")
                Text("Your place in each book, and your bookmarks, highlights and notes, are kept in step between your devices signed in to the same iCloud account. Nothing else is shared.")
            }
            .onChange(of: isOn) { _, on in CloudSync.shared.isEnabled = on }
        } header: {
            Text("iCloud")
        }
    }
}
