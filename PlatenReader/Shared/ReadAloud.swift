import Foundation
import NaturalLanguage

// Read aloud: the parts both apps share (docs/read-aloud.md). The shell
// supplies the text a block at a time (readaloud.js); a `SpeechEngine`
// speaks it; `ReadAloudController` keeps the two in step.

/// One sentence to read, with the name of its mark in the page (to
/// highlight it). A PDF's sentences have no mark.
struct ReadAloudSentence: Equatable, Sendable {
    var mark: String?
    var text: String
    /// Not words but a picture between them (`text` empty): reading turns
    /// to it, and if its page has no words, stays there a moment before
    /// going on (`ReadAloudController.showPicture`).
    var isPicture = false
    /// The chapter the sentence is in (anything that differs from one
    /// chapter to the next: a book's contents entry, a PDF's outline
    /// title), for the sleep timer's "End of Chapter"; nil where there are
    /// no chapters to go by.
    var chapter: String?
}

/// The sleep timer (the speaker's menu, while reading aloud): reading pauses
/// by itself after a time, or at the end of the chapter. It pauses rather
/// than stops, at the end of a sentence, so the place is kept and one press
/// (the speaker, or play on the lock screen) carries on.
enum ReadAloudSleepTimer: Hashable, Sendable {
    case minutes(Int)
    case endOfChapter

    /// The times offered.
    static let times: [ReadAloudSleepTimer] = [.minutes(15), .minutes(30), .minutes(45), .minutes(60)]

    /// The name in the menu: "15 minutes", "1 hour", "End of Chapter".
    var label: String {
        switch self {
        case .minutes(let minutes):
            return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
        case .endOfChapter:
            return String(localized: "End of Chapter")
        }
    }
}

/// A block of the book (a paragraph, a heading) as the shell sends it.
struct ReadAloudBlock: Equatable, Sendable {
    /// The block's own language, if the book marks it (`xml:lang`).
    var language: String?
    var sentences: [ReadAloudSentence]
    /// Whether the block is one paragraph (a book's), so the lock screen's
    /// forward and back can move a paragraph at a time. A PDF's blocks are
    /// batches of sentences, so they move a sentence at a time there.
    var isParagraph = true
}

/// What can be read aloud: a book (`BookSession`) or a PDF (`PDFReadAloud`).
/// Each app's reader starts and steers it from the speaker button; it gives
/// the voice its sentences and the page its marks.
@MainActor
protocol ReadAloudSource: AnyObject {
    /// Ready to read (the first page is on screen).
    var canReadAloud: Bool { get }
    /// The language to read in.
    var readAloudLanguage: String { get }
    /// Starts reading from the first sentence on the page on screen, or,
    /// `fromSelection`, from the sentence the selection noted by
    /// `noteReadAloudSelection` begins in.
    func startReadAloud(engine: SpeechEngine, fromSelection: Bool)
    /// Read Aloud from Here was chosen: keeps where the selection begins
    /// (and takes the selection away), for `startReadAloud`. Kept now, as a
    /// question about the voice may come before reading starts.
    func noteReadAloudSelection()
    func pauseReadAloud()
    func resumeReadAloud()
    func stopReadAloud()
    /// The reader chose another speed while reading: heard from the
    /// sentence being read.
    func changeReadAloudSpeed(_ speed: Double)
    /// The sleep timer: reading pauses itself at the end of the sentence
    /// being read once `time` has come, or at the end of the chapter being
    /// read (nil and false: no timer).
    func setReadAloudSleep(at time: Date?, atChapterEnd: Bool)
    /// Skips a paragraph forward (1) or back (-1) (the lock screen's next
    /// and previous; a sentence in a PDF, whose paragraphs are not known).
    func skipReadAloud(by delta: Int)
    /// The reader moved the page themselves: the page stops following the
    /// voice (no turning back to the sentence still being spoken) until
    /// reading starts again.
    func holdReadAloudPage()
}

/// What read aloud is doing, for the speaker button.
enum ReadAloudPhase: Equatable, Sendable {
    case off
    /// Started, waiting for the first words (text from the page, or the
    /// voice getting ready).
    case starting
    case playing
    case paused
}

/// The reader's choice of voice for English books, made in the dialog on
/// the first tap of the speaker button, or in Settings.
enum ReadAloudVoiceChoice: String, CaseIterable, Sendable {
    /// Not chosen yet: the first tap asks.
    case undecided
    /// Apple's voices.
    case apple
    /// The downloaded natural voice (Kokoro).
    case kokoro
}

/// Which engine reads a book.
enum SpeechEngineKind: Equatable, Sendable {
    /// Apple's voices, for this language.
    case apple(language: String)
    /// The downloaded natural voice (English only).
    case kokoro
    /// Ask the reader first (an English book, no choice made yet, and the
    /// natural voice can be offered).
    case askFirst(language: String)
}

// MARK: - Choosing the engine

enum SpeechEngineChooser {
    /// The language to read a book in: the book's own (`dc:language`), else
    /// the language of its text, else English. A book in several languages
    /// is read in the book's own (the spec: "Mixed-language books: use the
    /// book's language").
    static func language(book: String?, text: String?) -> String {
        if let book = normalised(book) { return book }
        if let text, !text.isEmpty {
            let recogniser = NLLanguageRecognizer()
            recogniser.processString(String(text.prefix(2000)))
            if let found = recogniser.dominantLanguage, found != .undetermined { return found.rawValue }
        }
        return "en"
    }

    /// "en_GB", "EN-gb" and the like as BCP 47 ("en-GB"); nil if empty.
    static func normalised(_ code: String?) -> String? {
        guard let code = code?.trimmingCharacters(in: .whitespaces), !code.isEmpty else { return nil }
        let parts = code.replacingOccurrences(of: "_", with: "-").split(separator: "-")
        guard let first = parts.first else { return nil }
        let rest = parts.dropFirst().map { $0.count == 2 ? $0.uppercased() : String($0) }
        return ([first.lowercased()] + rest).joined(separator: "-")
    }

    static func isEnglish(_ language: String) -> Bool {
        language.lowercased() == "en" || language.lowercased().hasPrefix("en-")
    }

    /// The engine for a book in `language`, given the reader's `choice`,
    /// whether the natural voice can be offered on this device
    /// (`kokoroOffered`: a new enough system and device) and whether it is
    /// downloaded (`kokoroInstalled`).
    static func choose(language: String, choice: ReadAloudVoiceChoice,
                       kokoroOffered: Bool, kokoroInstalled: Bool) -> SpeechEngineKind {
        guard isEnglish(language), kokoroOffered else { return .apple(language: language) }
        switch choice {
        case .apple: return .apple(language: language)
        case .kokoro: return kokoroInstalled ? .kokoro : .askFirst(language: language)
        case .undecided: return .askFirst(language: language)
        }
    }
}

// MARK: - Apple's voices

/// An installed Apple voice, as `AVSpeechSynthesisVoice` describes it
/// (kept apart from AVFoundation so the choice can be tested).
struct AppleVoiceInfo: Equatable, Sendable {
    enum Quality: Int, Comparable, Sendable {
        case standard = 1, enhanced = 2, premium = 3
        static func < (a: Quality, b: Quality) -> Bool { a.rawValue < b.rawValue }
    }
    var identifier: String
    var name: String
    /// BCP 47, "en-GB".
    var language: String
    var quality: Quality
}

enum AppleVoices {
    /// The best installed voice for `language`: Premium, then Enhanced,
    /// then a default voice; among voices of the same quality, one for the
    /// book's own region ("en-GB"), then the reader's region, then any.
    /// `preferred`: a voice the reader chose in Settings, used if it speaks
    /// the language.
    static func best(for language: String, among voices: [AppleVoiceInfo], preferred: String? = nil,
                     readerRegion: String? = Locale.current.region?.identifier) -> AppleVoiceInfo? {
        let base = baseLanguage(language)
        let matching = voices.filter { baseLanguage($0.language) == base }
        if let preferred, let voice = matching.first(where: { $0.identifier == preferred }) { return voice }
        let bookRegion = region(of: language)
        func score(_ voice: AppleVoiceInfo) -> (Int, Int) {
            let region = region(of: voice.language)
            let regionScore = region != nil && region == bookRegion ? 2 : (region != nil && region == readerRegion ? 1 : 0)
            return (voice.quality.rawValue, regionScore)
        }
        return matching.max { a, b in
            let (qa, ra) = score(a), (qb, rb) = score(b)
            return qa != qb ? qa < qb : (ra != rb ? ra < rb : a.name > b.name)
        }
    }

    /// Whether only a default-quality voice is installed for `language`
    /// (then the reader is told better ones can be added in Settings).
    static func onlyStandard(for language: String, among voices: [AppleVoiceInfo]) -> Bool {
        let base = baseLanguage(language)
        return !voices.contains { baseLanguage($0.language) == base && $0.quality > .standard }
    }

    static func baseLanguage(_ code: String) -> String {
        String(code.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").first ?? "")
    }

    static func region(of code: String) -> String? {
        let parts = code.replacingOccurrences(of: "_", with: "-").split(separator: "-")
        return parts.dropFirst().first { $0.count == 2 }.map { $0.uppercased() }
    }
}

// MARK: - The engine

/// Something that speaks sentences in order: Apple's voices
/// (`AppleSpeechEngine`) or the natural voice. It reports each sentence as
/// it starts and finishes, on the main thread, by the id it was given.
@MainActor
protocol SpeechEngine: AnyObject {
    var onStart: ((Int) -> Void)? { get set }
    var onFinish: ((Int) -> Void)? { get set }
    /// A word about to be spoken: the sentence's id and the word's place in
    /// its text (UTF-16, as JavaScript counts). Engines without word timing
    /// never call it; the page then underlines the whole sentence.
    var onWord: ((Int, NSRange) -> Void)? { get set }
    /// Speaking speed: 1 is normal, 0.5 half, 2 twice.
    var speed: Double { get set }
    /// Adds sentences after those already queued.
    func enqueue(_ sentences: [(id: Int, text: String)], language: String)
    func pause()
    func resume()
    /// Stops at once and forgets the queue.
    func stop()
}

// MARK: - Keeping text and speech in step

/// Feeds the engine from the page: asks for the next block while a few
/// sentences are still to be spoken (so there is no pause between blocks),
/// highlights each sentence as it starts, and stops at the end of the book.
@MainActor
final class ReadAloudController {
    /// More text is asked for while this many sentences are still to be
    /// spoken. Many: iOS suspends the page in the background, so the queue
    /// in hand is what is read at the lock screen until the app is opened
    /// again (readaloud.js sends about 20 at a time).
    nonisolated static let lookahead = 40

    let engine: SpeechEngine
    /// The language to read in (the book's).
    let language: String
    private(set) var phase: ReadAloudPhase = .off {
        didSet { if phase != oldValue { onPhase?(phase) } }
    }
    var onPhase: ((ReadAloudPhase) -> Void)?
    /// Asks the page for the next block (it answers with `receive`).
    var requestNext: (() -> Void)?
    /// A sentence is starting: the page turns to it (and underlines it, if
    /// no word timing follows).
    var mark: ((String) -> Void)?
    /// A word is starting: the page underlines it (the sentence's place,
    /// and the word's start and length in the sentence's text).
    var markWord: ((String, Int, Int) -> Void)?
    /// Reading reached the end without a single sentence to speak (a
    /// scanned PDF: pictures of pages, with no text in them).
    var onNothingToRead: (() -> Void)?
    /// Reading has reached a picture between the words: the page turns to
    /// it and answers whether that page has no words to read (call the
    /// handler once). If none, reading goes straight on; if so, it waits
    /// `pictureLinger` first, so a picture page (a plate, a page of a
    /// picture book, a cover) is seen rather than skipped past, or held on
    /// with no voice until the reader turns it by hand (asked for 27 Nov
    /// 2026). Unset: pictures are passed over.
    var showPicture: ((String, @escaping (Bool) -> Void) -> Void)?
    /// Reading is staying a moment on a page with no words before going on
    /// (`showPicture` answered yes): the reader is told why the voice has
    /// stopped (asked for 30 Nov 2026).
    var onPageWithoutWords: (() -> Void)?

    /// How long a page with only a picture on it stays before reading goes
    /// on.
    /// About a second (the reader asked, 29 Nov 2026; it was 2): long
    /// enough to see the page, short enough that a run of them moves on.
    nonisolated static let pictureLinger: TimeInterval = 1
    /// The longest the page is waited for when asked about a picture (in the
    /// background the page does not answer: reading goes on).
    nonisolated static let pictureAnswerTimeout: TimeInterval = 1

    private var queued: [Int: ReadAloudSentence] = [:]
    private var order: [Int] = []
    /// Each sentence's paragraph (a count of paragraph blocks received), for
    /// moving a paragraph at a time; none for a PDF's sentences.
    private var paragraphOf: [Int: Int] = [:]
    private var paragraphCount = 0
    private var nextID = 0
    private var awaitingBlock = false
    private var reachedEnd = false
    /// The sentences handed to the voice so far (those after a picture not
    /// yet shown wait: `feed`).
    private var given: Set<Int> = []
    /// A picture is being shown (the page asked, or the linger running):
    /// nothing more is given to the voice until it is done.
    private var atPicture = false
    /// The linger ended while reading was paused: it goes on at resume.
    private var pictureDoneWhilePaused = false
    /// Bumped by stop and skips, so a picture's late answer or linger from
    /// before is ignored.
    private var pictureGeneration = 0
    /// The pictures (by generation) whose answer has come.
    private var answeredPicture: Set<Int> = []
    /// Whether any words (not pictures) were ever given to read.
    private var anyWords = false

    // The sleep timer (`ReadAloudSleepTimer`; set through `setSleep`).
    /// Reading pauses at the end of the sentence being read once this time
    /// has come.
    private(set) var sleepAt: Date?
    /// Reading pauses when the chapter being read ends.
    private(set) var sleepAtChapterEnd = false
    /// The sleep timer is over: it paused the reading, or its time passed
    /// while reading was already paused (the menu's tick goes).
    var onSleepTimerDone: (() -> Void)?
    /// The time now (the tests set it).
    var now: () -> Date = { Date() }
    /// Each sentence's chapter, where it has one.
    private var chapterOf: [Int: String] = [:]
    /// The chapter of the sentence spoken last.
    private var chapterHeard: String?
    /// Paused by the sleep timer: the voice has been stopped, not paused
    /// (it had already begun the next sentence), so nothing more is handed
    /// to it until reading is resumed (which reads from the queue afresh).
    private var asleep = false

    /// This controller's lookahead (`lookahead`, smaller in the tests).
    let lookaheadCount: Int

    /// This controller's linger on a picture page, and wait for the page's
    /// answer (`pictureLinger`, `pictureAnswerTimeout`; shorter in the tests).
    let lingerTime: TimeInterval
    let answerTimeout: TimeInterval

    init(engine: SpeechEngine, language: String, lookahead: Int = ReadAloudController.lookahead,
         lingerTime: TimeInterval = ReadAloudController.pictureLinger,
         answerTimeout: TimeInterval = ReadAloudController.pictureAnswerTimeout) {
        self.engine = engine
        self.language = language
        lookaheadCount = lookahead
        self.lingerTime = lingerTime
        self.answerTimeout = answerTimeout
        engine.onStart = { [weak self] id in self?.started(id) }
        engine.onFinish = { [weak self] id in self?.finished(id) }
        engine.onWord = { [weak self] id, range in
            guard let self, let mark = self.queued[id]?.mark else { return }
            self.markWord?(mark, range.location, range.length)
        }
    }

    /// Reading begins; the caller has asked the page for the first block.
    func start() {
        phase = .starting
        awaitingBlock = true
        reachedEnd = false
    }

    /// A block from the page.
    func receive(_ block: ReadAloudBlock) {
        guard phase != .off else { return }
        awaitingBlock = false
        if block.isParagraph, !block.sentences.isEmpty { paragraphCount += 1 }
        var items: [(id: Int, text: String)] = []
        for sentence in block.sentences {
            let id = nextID
            nextID += 1
            if block.isParagraph { paragraphOf[id] = paragraphCount }
            if let chapter = sentence.chapter, !sentence.isPicture { chapterOf[id] = chapter }
            queued[id] = sentence
            order.append(id)
            items.append((id, sentence.text))
            if !sentence.isPicture { anyWords = true }
        }
        guard !items.isEmpty else { return askForMore() }
        // Nothing is being spoken (the voice was waiting for this block):
        // the sleep timer may be due before it.
        if given.isEmpty, !atPicture, phase != .paused, sleepIfDue() { return }
        feed()
        if order.count <= lookaheadCount { askForMore() }
    }

    /// Hands the voice the sentences in order that it does not have yet, up
    /// to the first picture still to be shown (those after it wait for it),
    /// and shows that picture once nothing before it is left to speak.
    private func feed() {
        guard !asleep else { return }
        var toSpeak: [(id: Int, text: String)] = []
        for id in order {
            guard let sentence = queued[id] else { continue }
            if sentence.isPicture { break }
            if given.insert(id).inserted { toSpeak.append((id, sentence.text)) }
        }
        if !toSpeak.isEmpty { engine.enqueue(toSpeak, language: language) }
        if let first = order.first, queued[first]?.isPicture == true, !atPicture { reachPicture(first) }
    }

    /// Reading has come to the picture `id` (nothing before it is left to
    /// speak): the page turns to it, and reading goes on after it, at once
    /// or after the linger.
    private func reachPicture(_ id: Int) {
        guard let sentence = queued[id] else { return }
        atPicture = true
        if phase == .starting { phase = .playing }
        pictureGeneration += 1
        let generation = pictureGeneration
        guard let showPicture, let mark = sentence.mark else { return pictureAnswered(id, linger: false, generation) }
        showPicture(mark) { [weak self] linger in
            Task { @MainActor in self?.pictureAnswered(id, linger: linger, generation) }
        }
        // No answer in time (the page asleep in the background): on at once.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.answerTimeout ?? 1))
            self?.pictureAnswered(id, linger: false, generation)
        }
    }

    /// The page's answer about the picture `id` (or the time-out's, whichever
    /// comes first): on at once, or after the linger.
    private func pictureAnswered(_ id: Int, linger: Bool, _ generation: Int) {
        guard generation == pictureGeneration, atPicture, !answeredPicture.contains(generation) else { return }
        answeredPicture.insert(generation)
        guard linger else { return leavePicture(id) }
        onPageWithoutWords?()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.lingerTime ?? 2))
            guard let self, generation == self.pictureGeneration else { return }
            self.leavePicture(id)
        }
    }

    /// Done with the picture `id`: what was held back goes to the voice (up
    /// to the next picture).
    private func leavePicture(_ id: Int) {
        if phase == .paused {
            pictureDoneWhilePaused = true
            return
        }
        atPicture = false
        queued[id] = nil
        order.removeAll { $0 == id }
        if order.isEmpty {
            if reachedEnd { stop() } else { phase = .starting; askForMore() }
            return
        }
        if sleepIfDue() { return }
        feed()
        if order.count <= lookaheadCount { askForMore() }
    }

    /// The page has nothing more (the end of the book).
    func endReached() {
        awaitingBlock = false
        reachedEnd = true
        guard order.isEmpty else { return }
        // Nothing was ever given to the voice: there is no text to read.
        let nothingRead = !anyWords && heard.isEmpty
        stop()
        if nothingRead { onNothingToRead?() }
    }

    func pause() {
        guard phase == .playing || phase == .starting else { return }
        engine.pause()
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        // The timer's time passed while reading was paused: the reader is
        // here and has asked to read on, so it is over (not one sentence
        // more and then a pause).
        if let sleepAt, now() >= sleepAt {
            self.sleepAt = nil
            onSleepTimerDone?()
        }
        // The speed was changed while paused: the sentence starts again at
        // the new one.
        if respeakOnResume || asleep {
            respeakOnResume = false
            engine.stop()
            return readFromQueue()
        }
        engine.resume()
        phase = order.isEmpty ? .starting : .playing
        // The picture's linger ended while paused: on from it now.
        if pictureDoneWhilePaused, let first = order.first, queued[first]?.isPicture == true {
            pictureDoneWhilePaused = false
            leavePicture(first)
        }
    }

    /// The speed was changed while paused (see `changeSpeed`).
    private var respeakOnResume = false

    /// The reader chose another speed. The voice may already have made the
    /// next sentences at the old one, so the sentence being read starts
    /// again, at the new speed, at once (or when a pause ends).
    func changeSpeed(_ speed: Double) {
        engine.speed = speed
        switch phase {
        case .off:
            return
        case .paused:
            respeakOnResume = !order.isEmpty
        case .playing, .starting:
            // Nothing being spoken (waiting for text, or on a picture page):
            // what comes next is made at the new speed anyway.
            guard !order.isEmpty, !atPicture else { return }
            engine.stop()
            readFromQueue()
        }
    }

    // MARK: - The sleep timer

    /// Sets the sleep timer (nil and false: none).
    func setSleep(at time: Date?, atChapterEnd: Bool) {
        sleepAt = time
        sleepAtChapterEnd = atChapterEnd
    }

    /// Whether the sleep timer is due before the next sentence: its time
    /// has come, or the next words are in another chapter than those just
    /// spoken.
    private var sleepIsDue: Bool {
        if let sleepAt, now() >= sleepAt { return true }
        guard sleepAtChapterEnd, let heard = chapterHeard,
              let next = order.first(where: { queued[$0]?.isPicture != true }),
              let chapter = chapterOf[next] else { return false }
        return chapter != heard
    }

    /// Pauses for the sleep timer if it is due, between sentences (called
    /// as one ends, or before the first of a block the voice was waiting
    /// for). The voice has usually begun the next sentence by a moment, so
    /// it is stopped, and that sentence is read from its start when reading
    /// is resumed.
    @discardableResult
    private func sleepIfDue() -> Bool {
        guard phase == .playing || phase == .starting, sleepIsDue else { return false }
        sleepAt = nil
        sleepAtChapterEnd = false
        engine.stop()
        forgetPictures()
        asleep = true
        respeakOnResume = true
        phase = .paused
        onSleepTimerDone?()
        return true
    }

    func stop() {
        respeakOnResume = false
        asleep = false
        sleepAt = nil
        sleepAtChapterEnd = false
        chapterOf.removeAll()
        chapterHeard = nil
        engine.stop()
        forgetPictures()
        queued.removeAll()
        order.removeAll()
        heard.removeAll()
        paragraphOf.removeAll()
        awaitingBlock = false
        phase = .off
    }

    /// The sentences heard last (the latest at the end), for skipping back.
    private var heard: [(id: Int, sentence: ReadAloudSentence)] = []

    /// Skips forward a sentence (`by` 1, the lock screen's next) or back
    /// one (-1, previous: the sentence before the one being read). Reading
    /// goes on (or starts again, if paused) from there.
    func skip(by delta: Int) {
        guard phase != .off, !order.isEmpty || !heard.isEmpty else { return }
        engine.stop()
        if delta > 0 {
            if let current = order.first {
                order.removeFirst()
                queued[current] = nil
            }
        } else if let previous = heard.popLast() {
            queued[previous.id] = previous.sentence
            order.insert(previous.id, at: 0)
        }
        readFromQueue()
    }

    /// Skips a paragraph forward (1, the lock screen's next: on from the
    /// next paragraph) or back (-1, previous: the start of this paragraph,
    /// or of the one before if none of this one has been heard yet). Where
    /// paragraphs are not known (a PDF), a sentence.
    func skipParagraph(by delta: Int) {
        guard phase != .off else { return }
        guard let current = order.first ?? heard.last?.id, let paragraph = paragraphOf[current] else {
            return skip(by: delta)
        }
        engine.stop()
        if delta > 0 {
            while let first = order.first, paragraphOf[first] == paragraph {
                order.removeFirst()
                queued[first] = nil
            }
        } else {
            let heardHere = heard.contains { paragraphOf[$0.id] == paragraph }
            let target = heardHere ? paragraph : (heard.last.flatMap { paragraphOf[$0.id] } ?? paragraph)
            while let last = heard.last, let p = paragraphOf[last.id], p >= target, p <= paragraph {
                heard.removeLast()
                queued[last.id] = last.sentence
                order.insert(last.id, at: 0)
            }
        }
        readFromQueue()
    }

    /// Any picture being shown is let go, and nothing is held back for one
    /// (the voice is about to be given the queue afresh, or stopped).
    private func forgetPictures() {
        pictureGeneration += 1
        atPicture = false
        pictureDoneWhilePaused = false
        given.removeAll()
    }

    /// Reading goes on (or starts again, if paused) from the first sentence
    /// queued, after a skip. (Pictures are passed over: the reader is
    /// moving through the book themselves.)
    private func readFromQueue() {
        asleep = false
        forgetPictures()
        for id in order where queued[id]?.isPicture == true { queued[id] = nil }
        order.removeAll { queued[$0] == nil }
        let items = order.compactMap { id in queued[id].map { (id: id, text: $0.text) } }
        given.formUnion(items.map(\.id))
        guard !items.isEmpty else {
            if reachedEnd { stop() } else { phase = .starting; askForMore() }
            return
        }
        phase = .starting
        engine.enqueue(items, language: language)
        engine.resume()
        if order.count <= lookaheadCount { askForMore() }
    }

    /// The sentences queued and not yet finished, in order (for tests).
    var pendingTexts: [String] { order.compactMap { queued[$0] }.filter { !$0.isPicture }.map(\.text) }

    private func askForMore() {
        guard !awaitingBlock, !reachedEnd, phase != .off else { return }
        awaitingBlock = true
        requestNext?()
    }

    private func started(_ id: Int) {
        guard let sentence = queued[id] else { return }
        if phase != .paused { phase = .playing }
        if let mark = sentence.mark { self.mark?(mark) }
        // Sentences after this one still to come; ask for more in time.
        if let index = order.firstIndex(of: id), order.count - index - 1 <= lookaheadCount { askForMore() }
    }

    private func finished(_ id: Int) {
        if let sentence = queued[id] {
            heard.append((id, sentence))
            if let chapter = chapterOf[id] { chapterHeard = chapter }
            // Enough to go back to the start of a long paragraph.
            if heard.count > 80 {
                let old = heard.removeFirst().id
                paragraphOf[old] = nil
                chapterOf[old] = nil
            }
        }
        queued[id] = nil
        given.remove(id)
        order.removeAll { $0 == id }
        // The sleep timer, between sentences.
        if sleepIfDue() { return }
        if let first = order.first, queued[first]?.isPicture == true {
            // Everything before a picture has been spoken: show it.
            if !atPicture { reachPicture(first) }
        } else if order.isEmpty {
            if reachedEnd { stop() } else if phase == .playing { phase = .starting; askForMore() }
        }
    }
}

// MARK: - The natural voice's availability

/// Whether the natural voice (Kokoro) can be offered on this device, and
/// whether it is downloaded (docs/read-aloud.md). Offered where the app can
/// download it (`downloadAvailable`, set by each app; from GitHub, "Hosting
/// the voice") on a device with the memory for it (`hasMemoryForIt`), or
/// where a pack is already installed.
enum KokoroVoice {
    /// Set by the app at launch: the voice pack can be downloaded here.
    nonisolated(unsafe) static var downloadAvailable = false

    /// Reading takes up to about 300 MB (the pronunciation lexicons, and the
    /// model's working memory for a piece of about ten seconds; the weights
    /// themselves are mapped from the file, not held); devices with 6 GB of
    /// memory or more (iPhone 13 Pro, iPhone 15 and later) keep that
    /// comfortably alongside the book (docs/read-aloud.md, Measurements).
    static var hasMemoryForIt: Bool { ProcessInfo.processInfo.physicalMemory >= 5_500_000_000 }

    static var isOffered: Bool { isInstalled || (downloadAvailable && hasMemoryForIt) }
    static var isInstalled: Bool { KokoroPack.installed != nil }

    /// The download's size (the dialog says it), and what it takes on the
    /// device once installed (Settings' Remove says it). From
    /// scripts/make-kokoro-pack.py: 81.8 MB zipped, 103.1 MB unpacked.
    static let downloadSize = Measurement(value: 82, unit: UnitInformationStorage.megabytes)
    static let installedSize = Measurement(value: 103, unit: UnitInformationStorage.megabytes)
}
