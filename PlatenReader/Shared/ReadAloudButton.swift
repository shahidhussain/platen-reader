import SwiftUI

/// What the speaker button does.
struct ReadAloudButtonActions {
    /// Starts reading, pauses or resumes, by what is happening now.
    var tap: () -> Void
    /// Stops reading (from the button's long-press menu).
    var stop: () -> Void
}

/// The speaker button (on the overlay bar: iOS's bottom bar, in the middle;
/// the Mac's bar): starts reading aloud from the current page; while reading, pauses
/// and resumes. A long press (Mac: a right-click) offers the speed, and
/// Stop Reading while reading. The usual player pattern (play and pause in
/// one button), with the speaker as the way in; the speed is a press away
/// for those who read by ear most of all, without a control of its own on
/// the bar for everyone else (9 Dec 2026). Settings › Read Aloud has it too.
struct ReadAloudButton: View {
    let phase: ReadAloudPhase
    let actions: ReadAloudButtonActions
    @ObservedObject private var settings = ReadAloudSettings.shared

    var body: some View {
        Button(action: actions.tap) {
            // On the bar (the Mac's, or iOS's bottom bar), sized and
            // coloured by it, as its other symbols are.
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
        }
        #if os(macOS)
        .help(Text(label))
        #endif
        .accessibilityLabel(Text(label))
        .contextMenu {
            // The speeds themselves, the one chosen ticked (one tap, not a
            // submenu's two); a change is heard at once (the sentence being
            // read starts again at the new speed).
            // (An inline picker's label is the section's heading.)
            Picker("Speed", selection: $settings.speed) {
                ForEach(ReadAloudSettings.speeds, id: \.self) { speed in
                    Text(ReadAloudSettings.speedText(speed)).tag(speed)
                }
            }
            .pickerStyle(.inline)
            if phase != .off {
                Button(role: .destructive, action: actions.stop) {
                    Label("Stop Reading", systemImage: "stop.fill")
                }
            }
        }
    }

    private var symbol: String {
        switch phase {
        case .off: return "speaker.wave.2"
        case .starting, .playing: return "pause.fill"
        case .paused: return "play.fill"
        }
    }

    private var label: LocalizedStringKey {
        switch phase {
        case .off: return "Read Aloud"
        case .starting, .playing: return "Pause Reading"
        case .paused: return "Resume Reading"
        }
    }
}
