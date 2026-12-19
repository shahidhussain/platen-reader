import Combine
import Foundation
import os

/// What the system's media controls (the lock screen on iOS, the media keys
/// and Control Centre's Now Playing on the Mac) do to the reading.
struct ReadAloudControls {
    var play: () -> Void
    var pause: () -> Void
    /// A sentence forward (1) or back (-1).
    var skip: (Int) -> Void
    /// Stops reading (another window began reading aloud, on the Mac).
    var stop: () -> Void
}

/// One button of a read-aloud question.
struct ReadAloudPromptButton {
    let title: String
    let action: () -> Void
}

/// What a reader window does for read aloud that is its platform's own:
/// asking questions, the download's sheet, and the system's Now Playing.
/// Each app's `ReaderBaseViewController` is one.
@MainActor
protocol ReadAloudHost: AnyObject {
    /// What reads aloud here (the book's session, the PDF's reader), once
    /// it is ready.
    var readAloudSource: ReadAloudSource? { get }
    /// A short message over the page that goes by itself (iOS: as "End of
    /// book" is shown). Nothing on the Mac yet.
    func readAloudNotice(_ text: String)
    /// Asks a question titled "Read Aloud": the buttons, then Cancel if
    /// `cancellable` (else a lone button acts as OK).
    func readAloudAsk(message: String, buttons: [ReadAloudPromptButton], cancellable: Bool)
    /// Downloads the natural voice with a progress sheet; `done` is told
    /// whether it is now installed.
    func readAloudDownloadVoice(done: @escaping (Bool) -> Void)
    /// Reading is about to go on after a pause (the speaker, or play on the
    /// lock screen, CarPlay or headphones): the audio is made ready first.
    /// On iOS the system may have taken the audio session while reading was
    /// paused and the app asleep; a voice told to play before the session is
    /// active again stays silent, though reading shows as playing (heard in
    /// a car with CarPlay, 30 Nov 2026).
    func readAloudAudioWillResume()
    /// Reading began: Now Playing shows the book, and the media controls
    /// work it.
    func readAloudAudioBegin(controls: ReadAloudControls)
    /// Now Playing kept up to date (the chapter, playing or paused).
    func readAloudAudioUpdate(chapter: String, playing: Bool)
    /// Reading stopped: Now Playing and the controls go.
    func readAloudAudioEnd()
}

/// Starting, pausing and restarting read aloud in a reader window, the same
/// on the Mac and iOS (docs/read-aloud.md). The speaker button (and on the
/// Mac, the menu and its key) calls `toggle`:
///
/// - Off: starts. An English book where the natural voice can be offered and
///   no choice has been made yet first asks which voice to use (Apple's, or
///   download the natural voice), and remembers the answer; every other book
///   reads straight away, with the best Apple voice for its language.
/// - Reading: pauses. Paused: goes on.
///
/// The text, the underline and the page turns are the reader's
/// `readAloudSource`'s (a book's `BookSession`, a PDF's `PDFReadAloud`).
@MainActor
final class ReadAloudStarter {
    private let state: ReaderState
    private weak var host: ReadAloudHost?
    /// Follows read aloud for Now Playing.
    private var watch: AnyCancellable?
    /// Reading aloud starts again on the page the reader moved to, once they
    /// have settled there (`pageMovedByHand`).
    private var handMoveRestart: DispatchWorkItem?

    /// Watches for reading that found no text, to say so.
    private var noTextWatch: AnyCancellable?
    /// Watches for pages with no words that reading moves past.
    private var pageWithoutWordsWatch: AnyCancellable?
    /// Watches the speed (the speaker's menu, or Settings) while reading.
    private var speedWatch: AnyCancellable?
    /// Watches the sleep timer chosen from the speaker's menu
    /// (`state.sleepTimer`).
    private var sleepWatch: AnyCancellable?
    /// When a timed sleep timer ends (nil: none, or End of Chapter).
    private var sleepEnds: Date?
    /// Takes a timed timer's tick off the menu if its time comes while
    /// reading is paused (while reading, the reading itself pauses on it).
    private var sleepExpiry: DispatchWorkItem?

    init(state: ReaderState, host: ReadAloudHost) {
        self.state = state
        self.host = host
        noTextWatch = state.$readAloudFoundNoText
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sayThereIsNoText() }
        pageWithoutWordsWatch = state.$readAloudPassedPageWithoutWords
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.host?.readAloudNotice(String(localized: "No readable text, moving to the next page"))
            }
        // A new speed is heard at once in the window reading aloud.
        speedWatch = ReadAloudSettings.shared.$speed
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] speed in
                guard let self, self.state.readAloud != .off else { return }
                log.info("read aloud: speed \(speed, privacy: .public)")
                self.source?.changeReadAloudSpeed(speed)
            }
        sleepWatch = state.$sleepTimer
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] timer in self?.sleepTimerChosen(timer) }
    }

    // MARK: - The sleep timer

    /// A sleep timer was chosen (or taken off, or it has done its job): a
    /// time counts from now. The reading itself pauses on it
    /// (`ReadAloudController`), at the end of a sentence, so it works with
    /// the phone locked, where this app's own timers may not run.
    private func sleepTimerChosen(_ timer: ReadAloudSleepTimer?) {
        sleepExpiry?.cancel()
        sleepExpiry = nil
        switch timer {
        case .minutes(let minutes):
            let ends = Date().addingTimeInterval(Double(minutes) * 60)
            sleepEnds = ends
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.sleepEnds == ends, self.state.readAloud == .paused else { return }
                self.state.sleepTimer = nil
            }
            sleepExpiry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(minutes) * 60, execute: work)
            log.info("read aloud: sleep timer, \(minutes, privacy: .public) minutes")
        case .endOfChapter:
            sleepEnds = nil
            log.info("read aloud: sleep timer, end of chapter")
        case nil:
            sleepEnds = nil
            log.info("read aloud: no sleep timer")
        }
        applySleepTimer()
    }

    /// Tells the reading about the timer (again after reading starts afresh
    /// from a page turned to by hand: the timer carries on).
    private func applySleepTimer() {
        source?.setReadAloudSleep(at: sleepEnds, atChapterEnd: state.sleepTimer == .endOfChapter)
    }

    /// Reading stopped at once because there is no text from here on (a
    /// scanned PDF: pictures of pages): says so, rather than just stopping.
    private func sayThereIsNoText() {
        log.info("read aloud: no text to read")
        host?.readAloudAsk(message: String(localized: "There’s no readable text here. Scanned books and PDFs hold pictures of their pages, not text that can be read aloud."),
                           buttons: [ReadAloudPromptButton(title: String(localized: "OK")) {}],
                           cancellable: false)
    }

    private var settings: ReadAloudSettings { .shared }
    private var source: ReadAloudSource? { host?.readAloudSource }

    func toggle() {
        guard let source else { return }
        switch state.readAloud {
        case .starting, .playing: source.pauseReadAloud()
        case .paused: resume()
        case .off: begin()
        }
    }

    /// Goes on after a pause: the audio first, then the reading.
    private func resume() {
        host?.readAloudAudioWillResume()
        source?.resumeReadAloud()
    }

    func stop() { source?.stopReadAloud() }

    /// The reader moved the page themselves while reading aloud: once they
    /// have stopped moving (0.6 s), reading starts again from the page they
    /// are on; if it was paused, it stops, so the speaker starts there.
    func pageMovedByHand() {
        guard state.readAloud != .off else { return }
        // At once: the page no longer follows the voice, so the sentence
        // still being read does not turn it back while the reader settles.
        source?.holdReadAloudPage()
        handMoveRestart?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restartHere() }
        handMoveRestart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Read Aloud from Here, from the menu over a selection: reading starts
    /// (or starts again, if it was going) from the sentence the selection
    /// begins in, with the same first-time questions as the speaker.
    func startFromSelection() {
        guard let source, source.canReadAloud else { return }
        handMoveRestart?.cancel()
        source.noteReadAloudSelection()
        log.info("read aloud: from the selection")
        begin(fromSelection: true)
    }

    private func restartHere() {
        guard let source, state.readAloud != .off else { return }
        let wasPaused = state.readAloud == .paused
        source.stopReadAloud()
        log.info("read aloud: the page was moved by hand; \(wasPaused ? "stopped" : "reading from there", privacy: .public)")
        if !wasPaused { begin() }
    }

    /// `fromSelection`: from the selection noted for Read Aloud from Here,
    /// rather than the page's top.
    private func begin(fromSelection: Bool = false) {
        guard let source, source.canReadAloud else { return }
        let language = source.readAloudLanguage
        let kind = SpeechEngineChooser.choose(language: language, choice: settings.choice,
                                              kokoroOffered: KokoroVoice.isOffered,
                                              kokoroInstalled: KokoroVoice.isInstalled)
        switch kind {
        case .apple(let language):
            noteIfOnlyStandardVoice(for: language) { [weak self] in
                self?.startReading(with: self?.appleEngine(), fromSelection: fromSelection)
            }
        case .kokoro:
            startReading(with: naturalEngine() ?? appleEngine(), fromSelection: fromSelection)
        case .askFirst(let language):
            askForVoice(language: language, fromSelection: fromSelection)
        }
    }

    /// The natural voice, if its pack is installed.
    private func naturalEngine() -> SpeechEngine? {
        guard let pack = KokoroPack.installed else { return nil }
        let engine = KokoroSpeechEngine(pack: pack, voice: settings.kokoroVoice)
        engine.speed = settings.speed
        return engine
    }

    private func appleEngine() -> SpeechEngine {
        let engine = AppleSpeechEngine()
        engine.preferredVoice = settings.appleVoice
        engine.speed = settings.speed
        return engine
    }

    private func startReading(with engine: SpeechEngine?, fromSelection: Bool = false) {
        guard let engine, let source, let host else { return }
        host.readAloudAudioBegin(controls: ReadAloudControls(
            play: { [weak self] in self?.resume() },
            pause: { [weak self] in self?.source?.pauseReadAloud() },
            skip: { [weak self] delta in self?.source?.skipReadAloud(by: delta) },
            stop: { [weak self] in self?.source?.stopReadAloud() }))
        watchReading()
        source.startReadAloud(engine: engine, fromSelection: fromSelection)
        if state.sleepTimer != nil { applySleepTimer() }
        let voice = engine is AppleSpeechEngine ? "Apple voice" : "natural voice"
        log.info("read aloud: started (\(source.readAloudLanguage, privacy: .public), \(voice, privacy: .public))")
    }

    /// Now Playing follows the reading (playing or paused, the chapter), and
    /// ends with it.
    private func watchReading() {
        watch = state.$readAloud.combineLatest(state.$chapter)
            // The phase is still .off as this starts watching (reading is
            // asked for just after), and that first .off, delivered a moment
            // later, was taken for the end: Now Playing and the lock screen's
            // controls were taken down as soon as they were put up, so they
            // never showed (the reader asked for them, 24 Nov 2026). Only an
            // .off after reading has begun ends them.
            .drop(while: { phase, _ in phase == .off })
            .receive(on: RunLoop.main)
            .sink { [weak self] phase, chapter in
                guard let self else { return }
                if phase == .off {
                    self.host?.readAloudAudioEnd()
                    self.watch = nil
                    // Reading is over: so is its sleep timer.
                    self.state.sleepTimer = nil
                } else {
                    self.host?.readAloudAudioUpdate(chapter: chapter, playing: phase != .paused)
                }
            }
    }

    // MARK: - The first time in an English book

    /// Where better Apple voices are added, in the system's settings.
    static var systemVoicesPlace: String {
        #if os(macOS)
        String(localized: "Better Apple voices can be added in System Settings › Accessibility › Read & Speak.")
        #else
        String(localized: "Better Apple voices can be added in Settings › Accessibility › Read & Speak › Voices.")
        #endif
    }

    /// Which voice for English books: Apple's, or download the natural one.
    /// The answer is remembered (Settings › Read Aloud can change it).
    private func askForVoice(language: String, fromSelection: Bool) {
        let voices = AppleSpeechEngine.installedVoices()
        let size = KokoroVoice.downloadSize.formatted(.measurement(width: .abbreviated, usage: .asProvided))
        var message = String(localized: "Choose a voice for English books. You can change it later in Settings › Read Aloud.")
        message += "\n\n" + String(localized: "The better voice is a one-time download of about \(size). Nothing about you is sent. It is used for English books only; other languages use Apple’s voices.")
        if AppleVoices.onlyStandard(for: language, among: voices) {
            message += "\n\n" + Self.systemVoicesPlace
        }
        host?.readAloudAsk(message: message, buttons: [
            ReadAloudPromptButton(title: String(localized: "Read with Apple Voice")) { [weak self] in
                ReadAloudSettings.shared.choice = .apple
                self?.startReading(with: self?.appleEngine(), fromSelection: fromSelection)
            },
            ReadAloudPromptButton(title: String(localized: "Download Better Voice (about \(size))")) { [weak self] in
                ReadAloudSettings.shared.choice = .kokoro
                if KokoroVoice.isInstalled {
                    self?.startReading(with: self?.naturalEngine(), fromSelection: fromSelection)
                } else {
                    self?.downloadNaturalVoice(fromSelection: fromSelection)
                }
            },
        ], cancellable: true)
    }

    // MARK: - Better Apple voices

    /// Where only a default-quality Apple voice is installed for the book's
    /// language, says once (for each language) that better ones can be added
    /// in the system's settings, then reads.
    private func noteIfOnlyStandardVoice(for language: String, then read: @escaping () -> Void) {
        let base = AppleVoices.baseLanguage(language)
        let key = Self.noteShownKey(base)
        guard AppleVoices.onlyStandard(for: language, among: AppleSpeechEngine.installedVoices()),
              !AppDefaults.store.bool(forKey: key) else { return read() }
        AppDefaults.store.set(true, forKey: key)
        let name = Locale.current.localizedString(forLanguageCode: base) ?? base
        #if os(macOS)
        let message = String(localized: "This book is read with the standard \(name) voice. Better Apple voices can be added in System Settings › Accessibility › Read & Speak.")
        #else
        let message = String(localized: "This book is read with the standard \(name) voice. Better Apple voices can be added in Settings › Accessibility › Read & Speak › Voices.")
        #endif
        host?.readAloudAsk(message: message, buttons: [
            ReadAloudPromptButton(title: String(localized: "OK"), action: read),
        ], cancellable: false)
    }

    /// The defaults key that says the note about better voices was shown
    /// for a language (automated runs set it, so a scripted start reads at
    /// once).
    static func noteShownKey(_ baseLanguage: String) -> String { "readAloudVoiceNoteShown.\(baseLanguage)" }

    // MARK: - The natural voice's download

    /// Downloads the natural voice, showing its progress with Cancel, then
    /// starts reading with it (or with Apple's voice if it did not come).
    func downloadNaturalVoice(fromSelection: Bool = false) {
        host?.readAloudDownloadVoice { [weak self] installed in
            guard let self else { return }
            self.startReading(with: installed ? self.naturalEngine() : self.appleEngine(), fromSelection: fromSelection)
        }
    }
}
