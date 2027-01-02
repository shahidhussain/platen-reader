import AppKit
import SystemConfiguration
import WebKit

/// App lifecycle: builds the menu bar, warms WebKit, keeps to one running
/// copy of the app, and shows the welcome window when there is nothing to
/// read.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settingsWindowController: SettingsWindowController?
    private var keyMonitor: Any?

    /// Another copy of Platen that was already running when this one
    /// started (say, a second build in another folder). This copy hands it
    /// any books it was asked to open, brings it forward and quits.
    private var existingInstance: NSRunningApplication?

    func applicationWillFinishLaunching(_ notification: Notification) {
        existingInstance = Self.otherRunningInstance()
        if existingInstance != nil { return }
        NSApp.mainMenu = MainMenu.build()
        // Start WebKit's content process now, so the first open does not pay
        // for it (spec: "Warm the WebKit content process at launch").
        WebViewWarmer.warm()
        // The open fonts that come with the app, for Settings' preview.
        BundledFonts.registerForPreviews()
        installCloseShortcut()
        // What the reader's other devices call this Mac when offering its
        // reading place ("Continue from Studio Mac at 62%?"; PositionSync):
        // its name in System Settings › General › Sharing.
        PositionSync.deviceName = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    }

    /// Help › Send Feedback…: an email to support (ProblemMail).
    @MainActor @objc func sendFeedback(_ sender: Any?) {
        ProblemMail.sendFeedback(window: NSApp.keyWindow)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let existing = existingInstance {
            // Give macOS a moment to deliver any "open these books" request
            // (handled below), then hand over and quit.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                existing.activate()
                NSApp.terminate(nil)
            }
            return
        }
        // Read aloud's natural voice can be offered for download, and
        // Apple's voice list (slow to read) is read now, in the background.
        KokoroDownload.prepare()
        AppleSpeechEngine.prepareVoices()
        // The on-device record of how the app has been running, for problem
        // reports (DiagnosticLog; it holds no book titles or file names).
        DiagnosticLog.shared.start()
        // What Home calls this Mac's own storage (iOS says "On My iPhone").
        StoragePlace.thisDevice = String(localized: "On My Mac")
        // Favourites kept elsewhere are copied to this Mac (and copies of
        // books no longer favourites deleted), as on iOS; looked at again
        // each time the app comes to the front.
        KeptBooks.start()
        OfflineCopies.shared.start()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { OfflineCopies.shared.sync() }
        }
        // If nothing was opened from Finder and no windows were restored,
        // show Home (the welcome, the first time).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            #if DEBUG
            // PLATEN_FOLDER_PATH=<folder>: Home opens on that folder, as if
            // just chosen (DebugHooks.swift).
            if let folder = ProcessInfo.processInfo.environment["PLATEN_FOLDER_PATH"] {
                HomeWindowController.shared.showChosen(folder: URL(fileURLWithPath: folder))
            }
            DebugHooks.seedHome()
            #endif
            // (A book from Finder may still be on its way in.)
            if !self.openingFromOutside, NSDocumentController.shared.documents.isEmpty,
               NSApp.windows.allSatisfy({ !$0.isVisible }) {
                HomeWindowController.shared.show()
            }
            #if DEBUG
            // Design checks: Home (or the welcome), as a snapshot.
            if NSDocumentController.shared.documents.isEmpty {
                DebugHooks.snapshotWindows(name: "home")
                // Again once the covers have had time to load.
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { DebugHooks.snapshotWindows(name: "home-settled") }
            }
            #endif
        }
    }

    /// Whether the app has been asked to open books from outside since it
    /// started, so that a slow one does not bring up Home at launch.
    private var openingFromOutside = false

    /// Books opened from Finder, the Dock or `open`. Handled here (rather
    /// than left to AppKit) so a second copy of the app can pass them on.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let existing = existingInstance, let appURL = existing.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration)
            return
        }
        openingFromOutside = true
        for url in urls {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, wasOpen, error in
                // (A book already open stays as it was first opened.)
                if !wasOpen { (document as? BookDocument)?.wasOpenedFromOutside = true }
                if let error { NSApp.presentError(error) }
            }
        }
    }

    /// File › Open Folder… (⇧⌘O): a folder of books, shown in Home.
    @objc func openFolder(_ sender: Any?) {
        HomeWindowController.shared.chooseFolder()
    }

    /// Window › Home (⇧⌘H).
    @objc func showHome(_ sender: Any?) {
        HomeWindowController.shared.show()
    }

    /// Set once the app starts quitting, so closing book windows on the way
    /// out does not bring Home back.
    static var isQuitting = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Self.isQuitting = true
        return .terminateNow
    }

    // Platen has no "new document".
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { HomeWindowController.shared.show() }
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// A copy handing over to the running one must not restore windows.
    func application(_ app: NSApplication, shouldRestoreSecureApplicationState coder: NSCoder) -> Bool {
        existingInstance == nil
    }

    private static func otherRunningInstance() -> NSRunningApplication? {
        #if DEBUG
        // The automated checks (scripts/run-debug.sh and the UI tests) launch
        // their own copy, even if the reader's own Platen is running.
        let env = ProcessInfo.processInfo.environment
        if env["PLATEN_SNAPSHOT_DIR"] != nil || env["PLATEN_TEST_HOME"] != nil { return nil }
        #endif
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first { $0 != NSRunningApplication.current && !$0.isTerminated }
    }

    /// ⌘W closes the front window, whatever inside it has keyboard focus.
    /// (The File > Close menu item does the same, but a web view or popover
    /// holding focus can keep the shortcut from reaching it.)
    private func installCloseShortcut() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w",
                  let window = event.window ?? NSApp.keyWindow, window.styleMask.contains(.closable),
                  window.attachedSheet == nil, !(window is NSPanel) else { return event }
            window.performClose(nil)
            return nil
        }
    }

    /// About Platen Reader: the system's panel, with the version (which the
    /// welcome window no longer shows) and no build number, which stays 1
    /// outside release builds and so says nothing.
    /// Platen Reader › About Platen Reader: Platen's own About window
    /// (AboutWindowController), in place of the standard panel, so it can
    /// carry the licence, privacy note, credits and acknowledgements.
    @MainActor @objc func showAbout(_ sender: Any?) {
        AboutWindowController.shared.show()
    }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindowController == nil { settingsWindowController = SettingsWindowController() }
        settingsWindowController?.showWindow(sender)
        settingsWindowController?.window?.makeKeyAndOrderFront(sender)
    }

    #if DEBUG
    /// Settings on a given tab (debug step "@settings:<n>").
    func showSettings(tab: Int) {
        showSettings(nil)
        if let tabs = settingsWindowController?.contentViewController as? NSTabViewController,
           tabs.tabViewItems.indices.contains(tab) {
            tabs.selectedTabViewItemIndex = tab
        }
    }
    #endif
}
