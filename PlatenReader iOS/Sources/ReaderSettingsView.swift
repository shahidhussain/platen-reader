import PlatenCore
import SwiftUI
import MessageUI
import UIKit

/// The settings on iOS: a sheet from the gear at the foot of the home
/// screen. They are about how the app works, so they live there, not among
/// the reader's buttons (every one of which is about the book being read).
///
/// Only what the reader's own popovers do not hold is here: one page or
/// scroll and the line width are in the Layout popover; text size, font,
/// line spacing and appearance in Aa. Each setting is in one place only.
/// The Mac's File Types tab has no iOS counterpart. Changes apply to any
/// open book straight away.
struct ReaderSettingsView: View {
    @ObservedObject var settings = ReaderSettings.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var composingFeedback = false
    /// Send Feedback asks first whether to attach the diagnostics file.
    @State private var askingAboutDiagnostics = false
    /// The diagnostics file to attach to the feedback, if the reader agreed.
    @State private var feedbackAttachment: URL?
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Reading") {
                    Picker("Page Turn", selection: $settings.pageTurnStyle) {
                        ForEach(PageTurnStyle.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Show Pages Left in Chapter", isOn: $settings.showPagesLeftInChapter)
                    Toggle("Show Time Left in Chapter", isOn: $settings.showTimeLeftInChapter)
                    // The explanation is the toggle's second line (the
                    // system's title-and-subtitle row), so it wraps beside
                    // the switch, which sits centred on both lines, instead
                    // of running under it with the title pressed against it
                    // (device testing, 22 Nov 2026).
                    Toggle(isOn: $settings.justify) {
                        Text("Justify Text")
                        Text("Lines flush at both sides, where the book asks for it. Off, lines end where their words do (ragged right), which leaves no wide gaps between words on a narrow screen.")
                    }
                    Toggle(isOn: $settings.hyphenate) {
                        Text("Hyphenate Text")
                        Text("Breaks long words at the ends of lines, so lines are more even and justified text has fewer wide gaps between words. Not used in books whose pages are laid out by the publisher.")
                    }
                    // Moved here from the Aa menu (the reader asked, 26 Dec
                    // 2026): it is set once, not while reading.
                    Toggle(isOn: $settings.ambientLight) {
                        Text("Ambient Light")
                        Text("A soft glow of the page’s own colours around it, in books and PDFs. Not with the Black theme, or with a PDF’s colours inverted.")
                    }
                }
                ReadAloudSettingsSection()
                OfflineSettingsSection()
                // Reading position shared with the reader's other devices.
                CloudSyncSettingsSection()
                Section {
                    Button("Clear Reading Positions and Bookmarks…", role: .destructive) { confirmClear = true }
                } footer: {
                    Text("Platen keeps only where you are in each book and your bookmarks, on this device.")
                }
                Section {
                    // An email to support: the composer as a sheet, after
                    // asking whether to attach the diagnostics file (asked
                    // for 1 Dec 2026: reports came without it). With no mail
                    // account, a mailto: link, which cannot carry a file
                    // (Share Diagnostics, below, sends it separately).
                    Button("Send Feedback…") {
                        if MFMailComposeViewController.canSendMail() {
                            askingAboutDiagnostics = true
                        } else if let url = ProblemReport.mailtoURL(subject: ProblemReport.feedbackSubject, body: "") {
                            openURL(url)
                        }
                    }
                    ShareLink(item: DiagnosticsFile(), preview: SharePreview("Platen Reader Diagnostics")) {
                        Text("Share Diagnostics…")
                    }
                } footer: {
                    Text("A record of how the app has been running (how long books took to open, moments it was slow to respond, errors), kept on this device to help with a problem report. It holds no book titles or file names, and leaves the device only if you share it.")
                }
                Section {
                    // About Platen Reader: a page of its own (the shared
                    // AboutView), where the iOS Settings app puts "About".
                    // Acknowledgements are reached from there.
                    NavigationLink {
                        ScrollView {
                            AboutView(icon: Image("AboutIcon"),
                                      copyToClipboard: { UIPasteboard.general.string = $0 })
                                .padding(.horizontal, 20)
                                .padding(.vertical, 24)
                                .frame(maxWidth: .infinity)
                        }
                        .navigationTitle(Text("About"))
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        LabeledContent("About Platen Reader", value: AboutInfo.version)
                    }
                    // Opens the website in the reader's browser; the app
                    // itself loads nothing (spec: no network).
                    Link(destination: AppLinks.website) {
                        LabeledContent("Website") {
                            Image(systemName: "arrow.up.right")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Link(destination: AppLinks.privacyPolicy) {
                        LabeledContent("Privacy Policy") {
                            Image(systemName: "arrow.up.right")
                                .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    // A little whimsy, unattributed (Slaughterhouse-Five).
                    Text(verbatim: "Poo-tee-weet?")
                        .font(.system(.footnote, design: .serif).italic())
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Clear all reading positions and bookmarks?", isPresented: $confirmClear,
                                titleVisibility: .visible) {
                Button("Clear", role: .destructive) {
                    try? PositionStore.shared.removeAll()
                    // What is shared through iCloud goes too.
                    PositionSync.shared.clear()
                    AnnotationSync.shared.clear()
                }
            } message: {
                Text("This cannot be undone.")
            }
            .alert("Include Diagnostics?", isPresented: $askingAboutDiagnostics) {
                Button("Include Diagnostics") { composeFeedback(withDiagnostics: true) }
                Button("Don’t Include") { composeFeedback(withDiagnostics: false) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(ProblemReport.feedbackDiagnosticsQuestion)
            }
            .sheet(isPresented: $composingFeedback) {
                FeedbackMailView(attachment: feedbackAttachment).ignoresSafeArea()
            }
        }
    }
}

extension ReaderSettingsView {
    /// The feedback email, with a fresh copy of the diagnostics file if the
    /// reader agreed to attach it.
    private func composeFeedback(withDiagnostics: Bool) {
        feedbackAttachment = withDiagnostics ? try? DiagnosticLog.shared.export() : nil
        composingFeedback = true
    }
}

/// The mail composer for Send Feedback, addressed to support with the
/// version and system in the subject, and the diagnostics file attached if
/// the reader said to include it. The reader sees it all, and can remove the
/// file, before sending from their own mail account.
private struct FeedbackMailView: UIViewControllerRepresentable {
    let attachment: URL?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients([AppLinks.supportEmail])
        mail.setSubject(ProblemReport.feedbackSubject)
        if let attachment, let data = try? Data(contentsOf: attachment) {
            mail.setMessageBody(ProblemReport.feedbackBodyWithDiagnostics, isHTML: false)
            mail.addAttachmentData(data, mimeType: "text/plain", fileName: attachment.lastPathComponent)
        }
        return mail
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: { dismiss() }) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let dismiss: () -> Void
        init(dismiss: @escaping () -> Void) { self.dismiss = dismiss }
        nonisolated func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult,
                                               error: Error?) {
            MainActor.assumeIsolated { dismiss() }
        }
    }
}

/// The diagnostics file (`DiagnosticLog`) as the share sheet takes it: a
/// copy made when the reader chooses where to send it, named for the day.
private struct DiagnosticsFile: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { _ in
            SentTransferredFile(try DiagnosticLog.shared.export())
        }
    }
}

