import SwiftUI

/// Settings › Sync Reading Position with iCloud, in both apps (iOS's
/// settings sheet, the Mac's Settings › Advanced): on unless turned off.
/// Off, nothing is read from or written to iCloud (PositionSync).
struct PositionSyncSettingsSection: View {
    @State private var isOn = PositionSync.shared.isEnabled

    var body: some View {
        Section {
            Toggle(isOn: $isOn) {
                Text("Sync Reading Position with iCloud")
                Text("Your place in each book is kept in step between your devices signed in to the same iCloud account. Nothing else is shared.")
            }
            .onChange(of: isOn) { _, on in PositionSync.shared.isEnabled = on }
        } header: {
            Text("iCloud")
        }
    }
}
