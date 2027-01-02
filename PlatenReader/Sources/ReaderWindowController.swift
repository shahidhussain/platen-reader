import AppKit
import os
import UniformTypeIdentifiers

/// The window for one book.
///
/// Chrome is hidden by default: the title bar is transparent, content extends
/// underneath it, and the title and window buttons fade in only with the
/// overlay or when the pointer reaches the top edge (as in IINA). The window
/// stays draggable by its top edge throughout.
final class ReaderWindowController: NSWindowController, NSWindowDelegate {
    /// What the window shows: the book reader (EPUB, MOBI, text) or the PDF
    /// reader, both through the class they share.
    private var readerViewController: ReaderBaseViewController? {
        contentViewController as? ReaderBaseViewController
    }

    init(document: BookDocument) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 360, height: 320)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isRestorable = true
        window.tabbingMode = .automatic
        super.init(window: window)

        window.delegate = self
        // PDFs are shown by PDFKit; everything else by the web reader.
        let isPDF = document.fileType.flatMap { UTType($0)?.conforms(to: .pdf) } == true
            || document.fileURL?.pathExtension.lowercased() == "pdf"
        contentViewController = isPDF ? PDFReaderViewController(document: document) : ReaderViewController(document: document)
        window.setContentSize(NSSize(width: 900, height: 780))
        // Remember the size of the last window; new windows cascade from it.
        shouldCascadeWindows = true
        // (Not in automated runs, PLATEN_TEST_HOME: a size saved from the
        // reader's own use, a full-screen-wide window say, changed the layout
        // the corpus checks see, 28 Nov 2026. They start at 900 by 780.)
        if ProcessInfo.processInfo.environment["PLATEN_TEST_HOME"] == nil {
            windowFrameAutosaveName = "PlatenReaderWindow"
        }
        if window.frame.origin == .zero { window.center() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The window shows the book's title rather than its file name.
    override func windowTitle(forDocumentDisplayName displayName: String) -> String {
        readerViewController?.bookTitle ?? displayName
    }

    func windowWillClose(_ notification: Notification) {
        #if DEBUG
        Logger(subsystem: "Platen Reader", category: "reader").info("Window closed")
        #endif
        readerViewController?.savePositionNow()
        readerViewController?.readAloudStarter.stop()
        // A folder on show reads itself again (the book may have been moved
        // or deleted meanwhile).
        NotificationCenter.default.post(name: .platenFolderShouldRefresh, object: nil)
        // When the last book closes, Home comes back, unless the book was
        // opened from Finder (or another app): then closing it is the end
        // of it. Home is still a click on the Dock icon away.
        if (document as? BookDocument)?.wasOpenedFromOutside == true { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if NSDocumentController.shared.documents.isEmpty, !AppDelegate.isQuitting {
                HomeWindowController.shared.show()
            }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        readerViewController?.reportLayoutToSettings()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        readerViewController?.fullScreenChanged()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        readerViewController?.fullScreenChanged()
    }
}
