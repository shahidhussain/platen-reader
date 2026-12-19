import XCTest

/// Tests of `ReadAloudStarter` (Shared/ReadAloudStarter.swift): what the
/// speaker button does in both apps (start, pause, resume, the first-time
/// question in English books), with a stand-in for the reader window and its
/// text.
@MainActor
final class ReadAloudStarterTests: XCTestCase {
    private var savedChoice: ReadAloudVoiceChoice!
    private var savedAvailable = false

    override func setUp() async throws {
        savedChoice = ReadAloudSettings.shared.choice
        savedAvailable = KokoroVoice.downloadAvailable
    }

    override func tearDown() async throws {
        ReadAloudSettings.shared.choice = savedChoice
        KokoroVoice.downloadAvailable = savedAvailable
    }

    func testWhileReadingTheButtonPausesThenResumes() {
        let (state, source, host) = make()
        let starter = ReadAloudStarter(state: state, host: host)
        state.readAloud = .playing
        starter.toggle()
        XCTAssertEqual(source.calls, ["pause"])
        state.readAloud = .paused
        starter.toggle()
        XCTAssertEqual(source.calls, ["pause", "audio ready", "resume"], "the audio is made ready before reading goes on")
        starter.stop()
        XCTAssertEqual(source.calls, ["pause", "audio ready", "resume", "stop"])
    }

    func testAnEnglishBookAsksWhichVoiceFirst() throws {
        try XCTSkipUnless(KokoroVoice.hasMemoryForIt, "the natural voice is not offered on this machine")
        KokoroVoice.downloadAvailable = true
        ReadAloudSettings.shared.choice = .undecided
        let (state, source, host) = make()
        let starter = ReadAloudStarter(state: state, host: host)
        starter.toggle()
        // Nothing read yet: the question is asked, with Apple's voice, the
        // download, and Cancel.
        XCTAssertEqual(source.calls, [])
        XCTAssertEqual(host.questions.count, 1)
        XCTAssertEqual(host.questions.first?.buttons.count, 2)
        XCTAssertEqual(host.questions.first?.cancellable, true)
    }

    func testChoosingTheDownloadDownloadsFirstAndRemembersTheChoice() throws {
        try XCTSkipUnless(KokoroVoice.hasMemoryForIt, "the natural voice is not offered on this machine")
        try XCTSkipIf(KokoroVoice.isInstalled, "the natural voice is installed here")
        KokoroVoice.downloadAvailable = true
        ReadAloudSettings.shared.choice = .undecided
        let (state, _, host) = make()
        let starter = ReadAloudStarter(state: state, host: host)
        starter.toggle()
        host.questions.first?.buttons[1].action()
        XCTAssertEqual(ReadAloudSettings.shared.choice, .kokoro)
        XCTAssertEqual(host.downloads, 1)
    }

    /// While reading, moving the page stops the page following the voice
    /// at once (it used to turn straight back to the sentence being read),
    /// before reading starts again from the new page.
    func testMovingThePageWhileReadingHoldsThePageAtOnce() {
        let (state, source, host) = make()
        let starter = ReadAloudStarter(state: state, host: host)
        state.readAloud = .playing
        starter.pageMovedByHand()
        XCTAssertEqual(source.calls, ["hold"])
    }

    /// Now Playing (the lock screen's controls and cover) stays up while
    /// reading starts: the reading state is still "off" for a moment as it
    /// begins, and taking that for the end took the controls straight down
    /// again, so they never showed (the reader asked for them, 24 Nov 2026).
    func testNowPlayingIsNotEndedAsReadingBegins() {
        ReadAloudSettings.shared.choice = .apple
        let (state, source, host) = make()
        AppDefaults.store.set(true, forKey: ReadAloudStarter.noteShownKey(AppleVoices.baseLanguage(source.readAloudLanguage)))
        let starter = ReadAloudStarter(state: state, host: host)
        starter.toggle()
        state.readAloud = .starting
        state.readAloud = .playing
        let waited = expectation(description: "updates delivered")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waited.fulfill() }
        wait(for: [waited], timeout: 2)
        XCTAssertEqual(host.audio.first, "begin")
        XCTAssertFalse(host.audio.contains("end"), "\(host.audio)")
        // Stopping does end it.
        state.readAloud = .off
        let ended = expectation(description: "end delivered")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { ended.fulfill() }
        wait(for: [ended], timeout: 2)
        XCTAssertEqual(host.audio.last, "end")
    }

    func testMovingThePageWhileOffDoesNothing() {
        let (state, source, host) = make()
        let starter = ReadAloudStarter(state: state, host: host)
        starter.pageMovedByHand()
        let waited = expectation(description: "past the restart delay")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { waited.fulfill() }
        wait(for: [waited], timeout: 2)
        XCTAssertEqual(source.calls, [])
    }

    func testMovingThePageWhilePausedStopsReading() {
        let (state, source, host) = make()
        let starter = ReadAloudStarter(state: state, host: host)
        state.readAloud = .paused
        starter.pageMovedByHand()
        let waited = expectation(description: "past the restart delay")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { waited.fulfill() }
        wait(for: [waited], timeout: 2)
        // The page stops following the voice at once; then, paused, it
        // stops (so the speaker starts again on the new page), rather than
        // reading from there.
        XCTAssertEqual(source.calls, ["hold", "stop"])
    }

    /// Reading that ends with nothing to say (a scanned PDF) is explained,
    /// rather than just stopping.
    func testReadingThatFindsNoTextSaysSo() {
        let (state, _, host) = make()
        let starter = ReadAloudStarter(state: state, host: host)
        state.readAloudFoundNoText += 1
        let waited = expectation(description: "the message")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waited.fulfill() }
        wait(for: [waited], timeout: 2)
        XCTAssertEqual(host.questions.count, 1)
        XCTAssertTrue(host.questions.first?.message.contains("no readable text") == true)
        withExtendedLifetime(starter) {}
    }

    /// A page with no words that reading moves past is announced over the
    /// page (iOS's notice), so the reader knows why the voice stopped.
    func testAPageWithoutWordsIsAnnounced() {
        let (state, _, host) = make()
        let starter = ReadAloudStarter(state: state, host: host)
        state.readAloudPassedPageWithoutWords += 1
        let waited = expectation(description: "the notice")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waited.fulfill() }
        wait(for: [waited], timeout: 2)
        XCTAssertEqual(host.notices, ["No readable text, moving to the next page"])
        XCTAssertTrue(host.questions.isEmpty, "a notice, not a question")
        withExtendedLifetime(starter) {}
    }

    /// Play on the lock screen or in CarPlay makes the audio ready before
    /// the reading goes on: it was silent while showing as playing, as iOS
    /// had taken the audio session while reading was paused (30 Nov 2026).
    func testPlayFromTheLockScreenMakesTheAudioReadyFirst() throws {
        ReadAloudSettings.shared.choice = .apple
        let (state, source, host) = make()
        AppDefaults.store.set(true, forKey: ReadAloudStarter.noteShownKey(AppleVoices.baseLanguage(source.readAloudLanguage)))
        let starter = ReadAloudStarter(state: state, host: host)
        starter.toggle()
        let controls = try XCTUnwrap(host.controls)
        source.calls.removeAll()
        controls.play()
        XCTAssertEqual(source.calls, ["audio ready", "resume"])
        withExtendedLifetime(starter) {}
    }

    /// Read Aloud from Here notes the selection at once (a question about
    /// the voice may come first, and the selection could be gone by then),
    /// then starts reading from it.
    func testReadAloudFromHereNotesTheSelectionThenStartsFromIt() {
        ReadAloudSettings.shared.choice = .apple
        let (state, source, host) = make()
        AppDefaults.store.set(true, forKey: ReadAloudStarter.noteShownKey(AppleVoices.baseLanguage(source.readAloudLanguage)))
        let starter = ReadAloudStarter(state: state, host: host)
        starter.startFromSelection()
        XCTAssertEqual(source.calls, ["note selection", "start from selection"])
        // The speaker afterwards starts from the page, as ever.
        source.calls.removeAll()
        state.readAloud = .off
        starter.toggle()
        XCTAssertEqual(source.calls, ["start"])
    }

    /// When the first-time question comes first, the answer still reads
    /// from the selection.
    func testReadAloudFromHereAfterTheVoiceQuestion() throws {
        try XCTSkipUnless(KokoroVoice.hasMemoryForIt, "the natural voice is not offered on this machine")
        KokoroVoice.downloadAvailable = true
        ReadAloudSettings.shared.choice = .undecided
        let (state, source, host) = make()
        AppDefaults.store.set(true, forKey: ReadAloudStarter.noteShownKey(AppleVoices.baseLanguage(source.readAloudLanguage)))
        let starter = ReadAloudStarter(state: state, host: host)
        starter.startFromSelection()
        XCTAssertEqual(source.calls, ["note selection"])
        host.questions.first?.buttons[0].action() // Apple's voice
        XCTAssertEqual(source.calls, ["note selection", "start from selection"])
    }

    private func make() -> (ReaderState, FakeSource, FakeHost) {
        let state = ReaderState()
        let source = FakeSource()
        let host = FakeHost(source: source)
        return (state, source, host)
    }
}

@MainActor
private final class FakeSource: ReadAloudSource {
    var calls: [String] = []
    var canReadAloud: Bool { true }
    var readAloudLanguage: String { "en-GB" }
    func startReadAloud(engine: SpeechEngine, fromSelection: Bool) { calls.append(fromSelection ? "start from selection" : "start") }
    func noteReadAloudSelection() { calls.append("note selection") }
    func pauseReadAloud() { calls.append("pause") }
    func resumeReadAloud() { calls.append("resume") }
    func stopReadAloud() { calls.append("stop") }
    func skipReadAloud(by delta: Int) { calls.append("skip \(delta)") }
    func holdReadAloudPage() { calls.append("hold") }
    func changeReadAloudSpeed(_ speed: Double) { calls.append("speed \(speed)") }
    func setReadAloudSleep(at time: Date?, atChapterEnd: Bool) {
        calls.append("sleep \(time == nil ? "no time" : "time") \(atChapterEnd ? "chapter" : "no chapter")")
    }
}

@MainActor
private final class FakeHost: ReadAloudHost {
    let source: FakeSource
    var questions: [(message: String, buttons: [ReadAloudPromptButton], cancellable: Bool)] = []
    var downloads = 0

    init(source: FakeSource) { self.source = source }

    var readAloudSource: ReadAloudSource? { source }
    func readAloudAsk(message: String, buttons: [ReadAloudPromptButton], cancellable: Bool) {
        questions.append((message, buttons, cancellable))
    }
    func readAloudDownloadVoice(done: @escaping (Bool) -> Void) { downloads += 1 }
    var notices: [String] = []
    var controls: ReadAloudControls?
    func readAloudAudioWillResume() { source.calls.append("audio ready") }
    func readAloudNotice(_ text: String) { notices.append(text) }
    var audio: [String] = []
    func readAloudAudioBegin(controls: ReadAloudControls) { audio.append("begin"); self.controls = controls }
    func readAloudAudioUpdate(chapter: String, playing: Bool) { audio.append(playing ? "playing" : "paused") }
    func readAloudAudioEnd() { audio.append("end") }
}
