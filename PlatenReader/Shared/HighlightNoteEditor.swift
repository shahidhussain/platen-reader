import PlatenCore
import SwiftUI

/// Writing or changing a highlight's note: the highlighted words above, the
/// note below. Shown as a sheet on the Mac and iOS alike; each app presents
/// it its own way (`sessionEditNote`). An empty note is no note.
struct HighlightNoteEditor: View {
    let highlight: BookRecord.Highlight
    /// Called with the note to keep (empty to remove it), or nil to cancel.
    let done: (String?) -> Void

    @State private var text: String
    @FocusState private var focused: Bool

    init(highlight: BookRecord.Highlight, done: @escaping (String?) -> Void) {
        self.highlight = highlight
        self.done = done
        _text = State(initialValue: highlight.note ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The words the note is about, marked in their colour.
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(highlight.style.colour)
                    .frame(width: 4)
                    .accessibilityHidden(true)
                Text(highlight.text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)

            TextEditor(text: $text)
                .font(.body)
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                .frame(minHeight: 120)
                .accessibilityLabel(Text("Note"))

            #if os(macOS)
            // The Mac: the buttons at the foot of the sheet.
            HStack {
                if highlight.note != nil {
                    Button(String(localized: "Delete Note"), role: .destructive) { done("") }
                }
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel) { done(nil) }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Save")) { done(text) }
                    .keyboardShortcut(.defaultAction)
            }
            #else
            if highlight.note != nil {
                Button(String(localized: "Delete Note"), role: .destructive) { done("") }
            }
            #endif
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 420)
        #endif
        .navigationTitle(highlight.note == nil ? String(localized: "Add Note") : String(localized: "Edit Note"))
        .onAppear { focused = true }
        #if os(iOS)
        // iOS: Cancel and Save in the sheet's bar, as the system's own sheets have them.
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Cancel"), role: .cancel) { done(nil) }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Save")) { done(text) }
            }
        }
        #endif
    }
}
