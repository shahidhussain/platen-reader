import AVFoundation
import Combine
import PlatenCore
import SwiftUI
import UIKit

/// What every reader screen has on iOS, whatever it shows: access to the
/// file, the controls over the page (ReaderChrome), the quiet progress
/// indicator, the failure message, the theme, and Close.
///
/// `ReaderViewController` (books, drawn by the web view) and
/// `PDFReaderViewController` (PDFs, drawn by PDFKit) are its two subclasses.
/// Each adds its page view and says how to carry out the commands
/// (`commands`). The Mac app has a class of the same name and shape.
class ReaderBaseViewController: UIViewController {
    let url: URL
    let state: ReaderState
    let settings = ReaderSettings.shared

    /// Called when the reader taps Close; the home screen dismisses us.
    var onClose: (() -> Void)?

    private(set) var chrome: ReaderChrome!
    private(set) var spinner: UIActivityIndicatorView!
    private(set) var failureHost: UIViewController?
    var cancellables: Set<AnyCancellable> = []
    /// The highlight whose menu is showing, where it is, and the menu's
    /// interaction (ReaderBaseViewController+Highlights.swift).
    var shownHighlight: BookRecord.Highlight?
    var shownHighlightRect: CGRect?
    var highlightMenuInteraction: UIEditMenuInteraction?

    /// True while we hold access to a file outside our sandbox (a book in
    /// Files, iCloud Drive or a file provider). Released when the reader
    /// goes away. Large books are read lazily, so access must last as long
    /// as the book is open, not just while it opens.
    private var accessingSecurityScope = false

    init(url: URL, state: ReaderState) {
        self.url = url
        self.state = state
        // "Opening “Sense and Sensibility”…" from the start, with the title
        // Recent Books knows, until the book's own is read.
        state.openingTitle = RecentList.books.item(at: url)?.displayName ?? FolderScanner.displayName(url)
        super.init(nibName: nil, bundle: nil)
        accessingSecurityScope = url.startAccessingSecurityScopedResource()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if accessingSecurityScope { url.stopAccessingSecurityScopedResource() }
    }

    // MARK: - For subclasses

    /// Carries out the commands: the book's session, or the PDF reader.
    var commands: ReaderCommands { fatalError("subclasses say how commands are carried out") }
    /// The view that draws the page.
    var pageView: UIView { fatalError("subclasses provide the page view") }
    /// A page is on screen (until then, a slow open shows the spinner).
    var hasShownPage: Bool { false }
    /// The title when nothing could be opened and no better one is known.
    var failureFallbackTitle: String { String(localized: "This book could not be opened.") }

    /// A setting or the system's appearance changed: re-style.
    func applySettings() { applyTheme() }
    func savePositionNow() {}

    // MARK: - View setup

    /// Call at the end of `loadView`, once the page view is in `root`: adds
    /// the controls and the progress indicator above it.
    func installChrome(in root: UIView) {
        let actions = OverlayActions(
            commands: commands,
            toggleContents: { [weak self] in
                self?.state.sidebarVisible.toggle()
                self?.chrome.restartHideTimer()
            },
            interacted: { [weak self] in self?.chrome.restartHideTimer() })
        let chrome = ReaderChrome(owner: self, state: state, actions: actions,
                                  sidebarActions: ContentsActions(commands: commands),
                                  close: { [weak self] in self?.close() },
                                  readAloud: offersReadAloud ? ReadAloudButtonActions(
                                      tap: { [weak self] in self?.readAloudTapped() },
                                      stop: { [weak self] in self?.stopReadingAloud() }) : nil,
                                  // Search highlights are temporary: they go
                                  // when the panel closes.
                                  sidebarClosed: { [weak self] in self?.commands.searchPanelClosed() })
        chrome.install(in: root)
        self.chrome = chrome

        // The glow behind the controls (`controlsBackdrop`): under the page,
        // over the ambient light, unseen until the controls come up.
        if let page = backdropPage {
            backdropGlow.frame = root.bounds
            backdropGlow.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            backdropGlow.contentMode = .scaleToFill
            backdropGlow.isUserInteractionEnabled = false
            backdropGlow.isAccessibilityElement = false
            backdropGlow.alpha = 0
            root.insertSubview(backdropGlow, belowSubview: page)
            chrome.onBackdrop = { [weak self] visible in self?.controlsBackdrop(visible) }
            // No bands behind the bars, from the first showing (`checkBands`).
            state.topBandOpacity = 0
            state.bottomBandOpacity = 0
        }

        // The page's colour over the page until its first page is drawn,
        // and pressed into place (PlatenPress.swift): under the controls,
        // the loading bar and the spinner.
        let cover = UIView(frame: root.bounds)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.isUserInteractionEnabled = false
        cover.backgroundColor = currentTheme.uiBackground
        root.insertSubview(cover, belowSubview: chrome.bottom.view)
        pressCover = cover

        // Quiet progress indicator, shown only if opening takes > 500 ms.
        spinner = UIActivityIndicatorView(style: .medium)
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyTheme()

        // Re-style whenever a global setting changes.
        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.applySettings() }
            .store(in: &cancellables)

        // Follow the system's Light and Dark switch (Automatic appearance).
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (reader: ReaderBaseViewController, _) in
            reader.applySettings()
        }

        // Scroll or pages is one setting for every book and PDF (spec,
        // "Reading modes and layout"): the Layout button changes it, and
        // this reader follows.
        settings.$defaultFlow
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] flow in self?.commands.followFlowSetting(flow) }
            .store(in: &cancellables)

        // Save when the app leaves the screen; it may be ended after that.
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.savePositionNow() }
            .store(in: &cancellables)
        // Stepping away (Control Centre, a call, the app switcher): the
        // place is saved, and goes to iCloud (PositionSync), there too.
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in self?.savePositionNow() }
            .store(in: &cancellables)
        // "Continue from Mac at 62%?" (ReaderBaseViewController+PositionOffer).
        watchPositionOffers()

        // A loading bar and a line saying what is happening, if opening
        // takes more than a moment (so quick opens show nothing).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.state.opening != nil, self.failureHost == nil else { return }
            self.showOpeningProgress()
        }
    }

    #if DEBUG
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // PLATEN_ANIMATION_SPEED=0.1: every animation in the window runs at
        // that speed, so a screenshot can catch one part-way (a page curl).
        if let speed = ProcessInfo.processInfo.environment["PLATEN_ANIMATION_SPEED"].flatMap(Float.init) {
            view.window?.layer.speed = speed
        }
    }
    #endif

    // The status bar and home indicator are hidden while reading and come
    // back with the controls (spec, "Layout").
    override var prefersStatusBarHidden: Bool { !(chrome?.isVisible ?? false) }
    override var prefersHomeIndicatorAutoHidden: Bool { !(chrome?.isVisible ?? false) }
    override var preferredStatusBarStyle: UIStatusBarStyle { currentTheme.isDark ? .lightContent : .darkContent }

    // MARK: - Opening progress

    private var openingHost: UIViewController?

    private func showOpeningProgress() {
        loadingWasShown = true
        let host = UIHostingController(rootView: OpeningProgressView(state: state))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.isUserInteractionEnabled = false
        host.view.alpha = 0
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            host.view.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        host.didMove(toParent: self)
        openingHost = host
        UIView.animate(withDuration: 0.2) { host.view.alpha = 1 }
        // Gone once the first page is on screen (or the book failed).
        state.$opening
            .filter { $0 == nil }
            .first()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.hideOpeningProgress() }
            .store(in: &cancellables)
    }

    private func hideOpeningProgress() {
        guard let host = openingHost else { return }
        openingHost = nil
        // Gone as the page appears: a quick fade, no pause (a pause left
        // the bar over the book).
        UIView.animate(withDuration: 0.12) { host.view.alpha = 0 } completion: { _ in
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }
    }

    // MARK: - The platen press (PlatenPress.swift)

    /// How this book came to be opened (the launch says if it went back to
    /// it by itself).
    var pressOccasion: PressOccasion = .open
    /// Set by the launch splash while it stands over this book: the press
    /// waits for it to go (it calls back at once if it has gone).
    var pressWaitsFor: ((@escaping () -> Void) -> Void)?
    /// The loading bar showed (here, or on the splash) before the page.
    var loadingWasShown = false
    private var pressCover: UIView?
    private var pressHost: UIViewController?
    private var pressSkipper: PressSkipRecogniser?

    /// A picture of the page area as it is now, for the press, and the
    /// ambient glow behind it if there is one (subclasses). Where the page
    /// is see-through over the glow, so is the picture.
    func pressPicture(_ done: @escaping (_ page: UIImage?, _ glow: UIImage?) -> Void) { done(nil, nil) }
    /// Whether the press showed the glow, which is then already on screen
    /// as it hands over (else the reader fades it in after).
    private(set) var pressShowedGlow = false

    /// The first page is drawn, under the cover: press it into place, or
    /// just take the cover away.
    func firstPageShown() {
        guard pressCover != nil, pressHost == nil else { return }
        guard pressOccasion.plays(loadingWasShown: loadingWasShown || pressWaitsFor != nil) else {
            log.info("press: not played (back to the book without the loading bar)")
            return endPress()
        }
        // Never stuck behind the cover, whatever happens to the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.pressHost == nil { self?.endPress() }
        }
        let asked = CACurrentMediaTime()
        pressPicture { [weak self] image, glow in
            log.info("press: picture ready in \(Int((CACurrentMediaTime() - asked) * 1000)) ms")
            guard let self, self.pressCover != nil else { return }
            guard let image, let cgImage = image.cgImage else { return self.endPress() }
            let play: () -> Void = { [weak self] in self?.playPress(cgImage, scale: image.scale, glow: glow?.cgImage) }
            if let wait = self.pressWaitsFor {
                self.pressWaitsFor = nil
                wait(play)
            } else {
                play()
            }
        }
    }

    private func playPress(_ image: CGImage, scale: CGFloat, glow: CGImage?) {
        guard let cover = pressCover, pressHost == nil else { return }
        var frozen: Double?
        #if DEBUG
        frozen = ProcessInfo.processInfo.environment["PLATEN_PRESS_FREEZE"].flatMap(Double.init)
        #endif
        let press = PlatenPressView(image: image, scale: scale,
                                    background: Color(uiColor: currentTheme.uiBackground), glow: glow,
                                    occasion: pressOccasion, start: .random(),
                                    reduceMotion: UIAccessibility.isReduceMotionEnabled,
                                    frozenAt: frozen) { [weak self] in self?.endPress() }
        let host = UIHostingController(rootView: press)
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.frame = cover.frame
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.safeAreaRegions = []
        addChild(host)
        cover.superview?.insertSubview(host.view, aboveSubview: cover)
        host.didMove(toParent: self)
        pressHost = host
        pressShowedGlow = glow != nil
        // Over when its time is up (SwiftUI's own word that an animation
        // has ended did not always come).
        let length = UIAccessibility.isReduceMotionEnabled ? PlatenMotion.Press.reducedDuration : pressOccasion.duration
        DispatchQueue.main.asyncAfter(deadline: .now() + length + 0.05) { [weak self, weak host] in
            if let host, self?.pressHost === host { self?.endPress() }
        }
        // Any touch ends it at once, and goes on to do what it does.
        let skipper = PressSkipRecogniser { [weak self] in self?.endPress() }
        view.addGestureRecognizer(skipper)
        pressSkipper = skipper
        log.info("press: \(self.pressOccasion == .open ? "opening" : "back to the book", privacy: .public)")
    }

    /// The press is over (or skipped, or not played): the page itself.
    func endPress() {
        #if DEBUG
        if pressHost != nil, ProcessInfo.processInfo.environment["PLATEN_PRESS_FREEZE"]?.isEmpty == false { return }
        #endif
        pressCover?.removeFromSuperview()
        pressCover = nil
        if let host = pressHost {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            pressHost = nil
        }
        if let skipper = pressSkipper {
            // Not from inside its own touch: taken off a moment later.
            pressSkipper = nil
            DispatchQueue.main.async { [weak self] in self?.view.removeGestureRecognizer(skipper) }
        }
        pressWaitsFor = nil
    }

    /// A key ends the press too.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if pressHost != nil { endPress() }
        super.pressesBegan(presses, with: event)
    }

    // MARK: - Failure and closing

    /// Shows why the book could not be opened, in place of the page.
    func showFailure(_ error: Error) {
        spinner.stopAnimating()
        endPress()
        guard failureHost == nil else { return }
        let host = UIHostingController(rootView: OpenFailureView(error: error, fallback: failureFallbackTitle) { [weak self] attachBook in
            guard let self else { return }
            ProblemMail.reportBook(error: error, bookURL: self.url, attachBook: attachBook, from: self)
        })
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.insertSubview(host.view, belowSubview: chrome.top.view)
        NSLayoutConstraint.activate([
            host.view.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            host.view.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            host.view.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor),
        ])
        host.didMove(toParent: self)
        failureHost = host
        // With no page to read, keep Close on screen (and nothing else).
        if state.title.isEmpty { state.title = url.deletingPathExtension().lastPathComponent }
        chrome.showCloseOnly()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The controls' margins follow the screen's shape (ReaderChrome).
        chrome?.updateEdges(in: view)
        layoutBackdropMask()
    }

    #if DEBUG
    /// One scripted step (see DebugHooks.swift): the steps both readers
    /// take. Subclasses handle their own and pass the rest here.
    /// More for "@report", from each reader (the native picture-only page).
    func debugReport() -> [String: Any] { [:] }

    func runDebugStep(_ step: String) {
        if step == "@close" {
            close()
        } else if step == "@readaloud" {
            // "@readaloud": the speaker button's tap. "@readaloud:stop": stop.
            // (The once-only note about better voices is taken as read, so
            // a scripted tap reads at once.)
            if let source = readAloudSource {
                let base = AppleVoices.baseLanguage(source.readAloudLanguage)
                AppDefaults.store.set(true, forKey: ReadAloudStarter.noteShownKey(base))
            }
            toggleReadAloud()
        } else if step.hasPrefix("@voice:"), let choice = ReadAloudVoiceChoice(rawValue: String(step.dropFirst(7))) {
            // "@voice:kokoro|apple|undecided": the choice for English books.
            ReadAloudSettings.shared.choice = choice
        } else if step == "@readaloud:stop" {
            readAloudSource?.stopReadAloud()
        } else if step == "@downloadvoice" {
            // The natural voice's download, as from the first-tap dialog.
            downloadNaturalVoice()
        } else if step == "@removevoice" {
            Task { await KokoroDownload.remove() }
        } else if step == "@outputchanged" {
            // As when Bluetooth headphones come or go (the natural voice).
            KokoroSpeechEngine.latest?.simulateOutputChange()
        } else if step == "@interrupt" {
            // As when another app starts playing: iOS stops our audio and
            // says the session was interrupted.
            KokoroSpeechEngine.latest?.simulateInterruption()
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification,
                                            object: AVAudioSession.sharedInstance(),
                                            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        } else if step == "@audiostate" {
            // Whether read aloud's audio is running, and its state.
            let running = KokoroSpeechEngine.latest.map { $0.audioIsRunning ? "running" : "stopped" } ?? "no natural voice"
            log.info("step result: audio \(running, privacy: .public), reading \(String(describing: self.state.readAloud), privacy: .public)")
        } else if step.hasPrefix("@skip:"), let delta = Int(step.dropFirst(6)) {
            // "@skip:1" / "@skip:-1": the lock screen's next and previous.
            readAloudSource?.skipReadAloud(by: delta)
        } else if step.hasPrefix("@theme:"), let choice = AppearanceChoice(rawValue: String(step.dropFirst(7))) {
            // "@theme:sepia": the page theme, as the Aa popover would set it.
            settings.appearance = choice
        } else if step == "@bookmark" {
            // "@bookmark": the Bookmark button (add, or remove).
            commands.toggleBookmark()
        } else if step.hasPrefix("@pageturn:"), let style = PageTurnStyle(rawValue: String(step.dropFirst(10))) {
            // "@pageturn:curl|slide|none": Settings › Page Turn.
            settings.pageTurnStyle = style
        } else if step.hasPrefix("@ambient:") {
            // "@ambient:on" / "@ambient:off": Aa > Ambient Light.
            settings.ambientLight = step.hasSuffix(":on")
        } else if step.hasPrefix("@layout:") {
            // "@layout:one|two|scroll", as the Layout popover sets it.
            switch step.dropFirst(8) {
            case "scroll": settings.defaultFlow = .scrolled
            case "two": settings.defaultFlow = .paginated; settings.pageLayout = .two
            default: settings.defaultFlow = .paginated; settings.pageLayout = .one
            }
        } else if step.hasPrefix("@rotate:") {
            // "@rotate:landscape" / "@rotate:portrait": turns the app's
            // interface as turning the phone would (the Simulator's own
            // device stays put; the app follows this request).
            let landscape = step.hasSuffix(":landscape")
            view.window?.windowScene?.requestGeometryUpdate(
                .iOS(interfaceOrientations: landscape ? .landscapeRight : .portrait)) { error in
                    log.notice("rotate failed: \(error.localizedDescription, privacy: .public)")
                }
        } else if step.hasPrefix("@controls:") {
            // "@controls:show" / "@controls:hide".
            chrome.setVisible(step.hasSuffix(":show"))
        } else if step.hasPrefix("@shot:") {
            // "@shot:<name>": a picture of the window as it is now, saved as
            // tmp/shots/<name>.png in the app's container, for
            // scripts/ios-matrix.py (taken by the app itself, so it shows
            // exactly the state after the steps before it).
            let name = String(step.dropFirst(6))
            guard let window = view.window else { return }
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shots", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? image.pngData()?.write(to: folder.appendingPathComponent("\(name).png"))
            log.notice("shot: \(name, privacy: .public)")
        } else if step.hasPrefix("@turnshots:") {
            // "@turnshots:<turn>:<name>" ("@turnshots:prev:back"): turns
            // the page and takes a picture of the window every 50 ms for
            // 0.7 s, as "@shot" does (<name>-00.png…): a turn frame by
            // frame, such as how the controls' backdrop looks while it turns.
            let parts = step.dropFirst(11).split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let turn = PageTurn(rawValue: parts[0]) else { return }
            let name = parts[1]
            commands.turn(turn)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shots", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for k in 0..<14 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(k)) { [weak self] in
                    guard let window = self?.view.window else { return }
                    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
                    }
                    try? image.pngData()?.write(to: folder.appendingPathComponent(String(format: "%@-%02d.png", name, k)))
                }
            }
        } else if step == "@newwindow" {
            // "@newwindow": opens this book in a new window, as "Open in New
            // Window" does (iPad; BookWindows).
            BookWindows.open(url: url, title: state.title)
            log.notice("new window asked for")
        } else if step == "@wait" {
            // Nothing: a pause of one step, for something to settle.
        } else if step == "@report" {
            // The reader's state for scripts/ios-matrix.py to check against
            // its screenshot: one line, "report: <base64 of the JSON>". In
            // base64 because the log viewer re-escapes characters of a book's
            // text (backslashes, some non-ASCII) and so broke the JSON.
            let report: [String: Any] = [
                "theme": currentTheme.background, "dark": currentTheme.isDark,
                "ambient": settings.ambientLight, "flow": state.flow.rawValue,
                "pageLayout": settings.pageLayout.rawValue, "columns": state.columnsOnScreen,
                "isPDF": state.isPDF, "spreads": state.pagesAreSpreads, "fixedLayout": state.isFixedLayout,
                "landscape": view.bounds.width > view.bounds.height,
                "controls": chrome.isVisible,
                "topBand": state.topBandColour ?? "", "bottomBand": state.bottomBandColour ?? "",
                "topBandNeeded": state.topBandOpacity > 0, "bottomBandNeeded": state.bottomBandOpacity > 0,
                "topBandOpacity": state.topBandOpacity, "bottomBandOpacity": state.bottomBandOpacity,
                "width": view.bounds.width, "height": view.bounds.height,
            ].merging(debugReport()) { _, new in new }
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
                log.notice("report: \(data.base64EncodedString(), privacy: .public)")
            }
        } else if step == "@orientation" {
            // The device's orientation against the app's: different (with
            // the device in a supported orientation) means rotation is held.
            let device = UIDevice.current.orientation
            let app = view.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .unknown
            log.notice("orientation: device \(device.isLandscape ? "landscape" : device.isPortrait ? "portrait" : "other", privacy: .public), app \(app.isLandscape ? "landscape" : "portrait", privacy: .public)")
        } else {
            log.notice("step not understood: \(step, privacy: .public)")
        }
    }
    #endif

    func close() {
        stopReadingAloud()
        savePositionNow()
        onClose?()
    }

    // MARK: - Read aloud (ReaderBaseViewController+ReadAloud.swift)

    /// Starts, pauses and restarts read aloud (shared with the Mac).
    private(set) lazy var readAloudStarter = ReadAloudStarter(state: state, host: self)

    /// Whether this reader has the speaker button.
    var offersReadAloud: Bool { false }
    /// What reads aloud here (the book's session, the PDF's reader), once
    /// it is ready.
    var readAloudSource: ReadAloudSource? { nil }
    func readAloudTapped() { toggleReadAloud() }
    func stopReadingAloud() { readAloudStarter.stop() }

    /// VoiceOver's two-finger scrub (the "back" gesture): closes the book,
    /// as Close does.
    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    // MARK: - Theme

    var currentTheme: Theme { settings.theme(for: traitCollection) }

    /// The colour around the page, and our own controls following the page's
    /// lightness rather than the system's.
    func applyTheme() {
        let theme = currentTheme
        view.backgroundColor = theme.uiBackground
        pressCover?.backgroundColor = theme.uiBackground
        state.pageColour = theme.background
        overrideUserInterfaceStyle = theme.interfaceStyle
        refreshBackdropForTheme()
        setNeedsStatusBarAppearanceUpdate()
    }

    // MARK: - Whether the controls need bands

    private var bandCheck: DispatchWorkItem?
    private static let bandQueue = DispatchQueue(label: "org.platenreader.band-check", qos: .utility)

    /// A small picture of what lies behind the controls: the page, its
    /// picture and the glow, without the controls themselves. Each reader
    /// makes its own; nil if it cannot.
    func backdropSnapshot(width: CGFloat, done: @escaping (UIImage?) -> Void) { done(nil) }

    /// Works out, a moment after the page settles (a turn, a scroll, a new
    /// glow, a new theme), whether the title and the bottom controls need a
    /// band behind them (`GlowBand.needsBand`), so the answer is ready
    /// before they are next shown.
    func scheduleBandCheck(after delay: TimeInterval = 0.4) {
        bandCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.checkBands() }
        bandCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func checkBands() {
        // With the backdrop (the page see-through under the bars, over its
        // glow), the bars need no bands of their own.
        if backdropPage != nil {
            if state.topBandOpacity != 0 { state.topBandOpacity = 0 }
            if state.bottomBandOpacity != 0 { state.bottomBandOpacity = 0 }
            return
        }
        guard let chrome, view.bounds.width > 0 else { return }
        let bounds = view.bounds
        // Where the controls' text and buttons are: the top bar from below
        // the status bar to its last line, and the bottom bar from its first
        // line to the bottom (each without the room left for the band's
        // fade). The status bar's strip is left out: a picture of the page
        // can be solid black there (the Simulator), which is not on screen.
        // Each reaches a little past the controls' text (12 points): a line
        // of the page just beside it shows through behind it as much as one
        // under it (the last line of a Sepia page behind the location line,
        // 26 Nov 2026).
        let safeTop = view.safeAreaInsets.top
        let topArea = CGRect(x: 0, y: safeTop, width: bounds.width,
                             height: max(0, chrome.top.view.frame.maxY - 20 + 12 - safeTop))
        let bottomFrame = chrome.bottom.view.frame
        let bottomArea = CGRect(x: 0, y: bottomFrame.minY + 24 - 12, width: bounds.width,
                                height: max(0, bounds.maxY - bottomFrame.minY - 24 + 12))
        let theme = currentTheme
        let page = GlowBand.RGB(hex: theme.background)
        let backdrop = theme.uiBackground
        // Scroll layout: the text keeps moving under the controls, so an
        // answer from a picture taken a moment ago goes stale (a blank
        // stretch under the title, then text scrolled up behind a
        // see-through header; device testing, 25 Nov 2026). Always solid,
        // in the colour of what is behind.
        let scrolling = state.flow == .scrolled
        // Sharp enough to see lines of text (each about two pixels tall).
        backdropSnapshot(width: 180) { [weak self] image in
            guard let cg = image?.cgImage else { return }
            // Measured off the main thread: a few hundred thousand pixels
            // would hold up taps for a noticeable moment (profiled: about
            // 170 ms on the main thread in the Simulator).
            Self.bandQueue.async {
                let scale = CGFloat(cg.width) / bounds.width
                let pixels = Self.pixels(of: cg, over: backdrop)
                func sample(_ area: CGRect) -> [GlowBand.RGB] {
                    let rows = max(0, Int(area.minY * scale))..<min(cg.height, Int(area.maxY * scale))
                    return rows.flatMap { y in pixels[(y * cg.width)..<((y + 1) * cg.width)] }
                }
                let top = GlowBand.backing(behind: sample(topArea), width: cg.width, darkTheme: theme.isDark, page: page)
                let bottom = GlowBand.backing(behind: sample(bottomArea), width: cg.width, darkTheme: theme.isDark, page: page)
                DispatchQueue.main.async {
                    // Not an answer for a page in another layout or theme.
                    guard let self, (self.state.flow == .scrolled) == scrolling,
                          self.currentTheme.background == theme.background else { return }
                    let state = self.state
                    if state.topBandColour != top.colour.hex { state.topBandColour = top.colour.hex }
                    if state.bottomBandColour != bottom.colour.hex { state.bottomBandColour = bottom.colour.hex }
                    let topOpacity = scrolling ? 1 : top.opacity, bottomOpacity = scrolling ? 1 : bottom.opacity
                    if state.topBandOpacity != topOpacity { state.topBandOpacity = topOpacity }
                    if state.bottomBandOpacity != bottomOpacity { state.bottomBandOpacity = bottomOpacity }
                }
            }
        }
    }

    /// Every pixel of a (small) picture, as colours, laid over `backdrop`
    /// (where the picture is see-through, the page's colour shows).
    private static func pixels(of image: CGImage, over backdrop: UIColor) -> [GlowBand.RGB] {
        let (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
        context.setFillColor(backdrop.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0, to: bytes.count, by: 4).map {
            GlowBand.RGB(r: Double(bytes[$0]) / 255, g: Double(bytes[$0 + 1]) / 255, b: Double(bytes[$0 + 2]) / 255)
        }
    }

    // MARK: - The controls' backdrop

    /// Behind the controls, the same light as ambient light. Three layers,
    /// bottom to top: the glow (the page's own colours), the page, the
    /// controls. When the controls come up, the page turns see-through
    /// only in the strips where the top and bottom bars sit, fading back to
    /// solid towards the middle, so there the glow shows through and the
    /// bars sit on it; the rest of the page is untouched. When they go, the
    /// page is solid again. (The reader's design, 5 Dec 2026: the first try
    /// faded the whole page, which was not it.)
    ///
    /// This replaces the bands of the page's colour behind the bars
    /// (`checkBands` no longer shows them). On a page of plain text the
    /// glow is close to the theme's own colour, so the strips look much as
    /// the bands did; on covers, pictures and PDFs they take the page's
    /// colours.
    ///
    /// How much of the page shows right under the bars' text: none. The page
    /// is translucent in the fade between (`backdropFade`), so it is seen
    /// to go on under the bars, and gone where their text is. At 0.15, and
    /// even 0.06, the last line of the page's large type still caught the
    /// eye behind the small location line (Simulator, 5 Dec 2026).
    static let backdropEdgeOpacity: CGFloat = 0
    /// How far the page takes to come back to solid past each bar's
    /// controls, in points.
    static let backdropFade: CGFloat = 56

    /// The view whose edges turn see-through: the page and everything drawn
    /// with it, page turns included (nil: no backdrop, and the bands as
    /// before). Each reader gives its page holder, which fills its view.
    var backdropPage: UIView? { nil }

    /// Makes the glow of the page on screen, unmasked (it fills the
    /// screen), and hands it back on the main thread; nil if there is none.
    func makeBackdropGlow(_ done: @escaping (UIImage?) -> Void) { done(nil) }

    private let backdropGlow = UIImageView()
    /// The page's mask while the controls are up: solid in the middle,
    /// see-through under the bars.
    private let backdropMask = CAGradientLayer()
    /// The glow's mask, the other way round: the glow only in the strips.
    /// With Ambient Light on, a book's paper colour is the reader's own
    /// background, below the glow (the page itself is see-through), so a
    /// glow filling the screen covered the paper everywhere: in Light, a
    /// dark glow over the whole page (Simulator, 5 Dec 2026).
    private let backdropGlowMask = CAGradientLayer()
    /// Counts showings, so a glow made for controls already gone (or shown
    /// again since) is dropped.
    private var backdropShowing = 0
    private var backdropShown = false
    /// The theme the glow was last made in (its background colour).
    private var backdropTheme: String?

    /// The mask's stops for the bars where they are now: the opacity down
    /// the page, from the top.
    private func backdropStops(height: CGFloat) -> (colours: [CGColor], locations: [NSNumber]) {
        let edge = UIColor.black.withAlphaComponent(Self.backdropEdgeOpacity).cgColor
        let solid = UIColor.black.cgColor
        guard let chrome, height > 0 else { return ([solid, solid], [0, 1]) }
        // Where the top bar's controls end, and the bottom bar's begin
        // (each bar's own band fade, which it no longer shows, left out).
        // Each strip reaches a little past the bars' text (`clearance`):
        // a line of the page just beside it fights with it as much as one
        // under it.
        let clearance: CGFloat = 16
        let top = min(chrome.headerBottom + clearance, height / 2)
        let bottom = max(chrome.bottom.view.frame.minY + 24 - clearance, height / 2)
        let fade = Self.backdropFade
        let stops: [CGFloat] = [0, top, min(top + fade, height / 2), max(bottom - fade, height / 2), bottom, height]
        return ([edge, edge, solid, solid, edge, edge], stops.map { NSNumber(value: Double($0 / height)) })
    }

    private func controlsBackdrop(_ visible: Bool) {
        guard let page = backdropPage else { return }
        backdropShowing += 1
        let showing = backdropShowing
        let duration: TimeInterval = UIAccessibility.isReduceMotionEnabled ? 0 : 0.25
        guard visible else {
            guard backdropShown else { return }
            backdropShown = false
            // Back to solid, then no mask at all.
            let solid = UIColor.black.cgColor
            animateBackdropMask(to: Array(repeating: solid, count: backdropMask.colors?.count ?? 2), duration: duration) {
                [weak self, weak page] in
                guard let self, !self.backdropShown else { return }
                page?.layer.mask = nil
                self.backdropGlow.alpha = 0
            }
            return
        }
        makeBackdropGlow { [weak self] glow in
            guard let self, showing == self.backdropShowing, self.chrome.isVisible else { return }
            self.backdropGlow.image = glow
            // No glow (none could be made): the theme's own colour shows
            // through instead.
            self.backdropGlow.backgroundColor = self.currentTheme.uiBackground
            self.backdropGlow.alpha = 1
            let stops = self.backdropStops(height: page.bounds.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.backdropGlowMask.frame = self.backdropGlow.bounds
            self.backdropGlowMask.locations = stops.locations
            self.backdropGlowMask.colors = Self.inverse(stops.colours)
            self.backdropGlow.layer.mask = self.backdropGlowMask
            self.backdropMask.frame = page.bounds
            if !self.backdropShown || page.layer.mask == nil {
                // From solid everywhere, with the stops where they will be.
                self.backdropMask.colors = Array(repeating: UIColor.black.cgColor, count: stops.colours.count)
            }
            self.backdropMask.locations = stops.locations
            page.layer.mask = self.backdropMask
            CATransaction.commit()
            self.backdropShown = true
            self.animateBackdropMask(to: stops.colours, duration: duration, done: nil)
        }
    }

    private var backdropRefresh: DispatchWorkItem?

    /// The page changed (a turn, a jump) with the controls up: the strips
    /// take the new page's glow, faded in, once it has settled (turns come
    /// in runs). Each reader calls this when the page moves.
    func backdropPageChanged() {
        guard backdropShown else { return }
        backdropRefresh?.cancel()
        let showing = backdropShowing
        let work = DispatchWorkItem { [weak self] in
            self?.makeBackdropGlow { [weak self] glow in
                guard let self, let glow, self.backdropShown, showing == self.backdropShowing else { return }
                UIView.transition(with: self.backdropGlow, duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.3,
                                  options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    self.backdropGlow.image = glow
                }
            }
        }
        backdropRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// The glow's mask from the page's: where the page shows, the glow does
    /// not, and the other way round.
    private static func inverse(_ colours: [CGColor]) -> [CGColor] {
        colours.map { UIColor.black.withAlphaComponent(1 - $0.alpha).cgColor }
    }

    /// The theme changed with the controls up: a new glow, once the page has
    /// been drawn in the new colours (the old one is of the old colours).
    private func refreshBackdropForTheme() {
        // applyTheme runs for every setting: only a new theme counts here.
        let theme = currentTheme.background
        defer { backdropTheme = theme }
        guard backdropShown, backdropTheme != nil, backdropTheme != theme else { return }
        backdropGlow.image = nil
        backdropGlow.backgroundColor = currentTheme.uiBackground
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.backdropShown, self.chrome.isVisible else { return }
            self.controlsBackdrop(true)
        }
    }

    private func animateBackdropMask(to colours: [CGColor], duration: TimeInterval, done: (() -> Void)?) {
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        let animation = CABasicAnimation(keyPath: "colors")
        animation.fromValue = backdropMask.presentation()?.colors ?? backdropMask.colors
        animation.toValue = colours
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        backdropMask.colors = colours
        backdropMask.add(animation, forKey: "colors")
        CATransaction.commit()
    }

    /// The window changed size with the controls up: the strips follow the
    /// bars.
    private func layoutBackdropMask() {
        guard backdropShown, let page = backdropPage, page.layer.mask === backdropMask else { return }
        let stops = backdropStops(height: page.bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropMask.frame = page.bounds
        backdropMask.locations = stops.locations
        backdropGlowMask.frame = backdropGlow.bounds
        backdropGlowMask.locations = stops.locations
        CATransaction.commit()
    }

    // MARK: - Bands over the ambient glow

    /// The ambient glow on show changed: the bands behind the controls are
    /// worked out again from what is now behind them (`checkBands`), once
    /// it has faded in (about a third of a second).
    func glowChanged(_ glow: UIImage?) {
        scheduleBandCheck(after: 0.5)
    }
}

/// Notices the first touch anywhere on the reader while the press plays,
/// without taking it: it fails at once, so the touch carries on to the page
/// or the controls as usual.
private final class PressSkipRecogniser: UIGestureRecognizer {
    private let touched: () -> Void

    init(touched: @escaping () -> Void) {
        self.touched = touched
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        touched()
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
