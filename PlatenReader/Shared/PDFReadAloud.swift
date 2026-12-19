import Foundation
import PDFKit

/// What the PDF reader on screen does for read aloud: turn to a page, and
/// underline words (each app's `PDFReaderViewController`).
@MainActor
protocol PDFReadAloudHost: AnyObject {
    /// The first page on screen, where reading starts.
    var readAloudStartPage: Int { get }
    /// Every page on screen (two side by side, or one).
    var readAloudVisiblePages: [Int] { get }
    /// Where the selection begins (its page, and the offset in that page's
    /// text), if text is selected; for Read Aloud from Here.
    var readAloudSelectionStart: (page: Int, offset: Int)? { get }
    /// Takes the selection away (reading from it underlines in its place).
    func readAloudClearSelection()
    /// Shows `page`, if it is not on screen already.
    func readAloudShow(page: Int)
    /// Underlines these parts of the pages' text, in place of what was
    /// underlined before (none: takes the underline away).
    func readAloudUnderline(_ ranges: [(page: Int, range: NSRange)])
}

/// Read aloud in a PDF (docs/read-aloud.md, "PDFs"): the pages' text as
/// sentences for the voice (`PDFReadAloudText`, which leaves out headers,
/// footers and page numbers), and the voice's progress back on the page.
///
/// The text is read from a second copy of the document on a background
/// queue, a few pages ahead of the voice, so the copy on screen is only
/// touched from the main thread.
@MainActor
final class PDFReadAloud: ReadAloudSource {
    private let state: ReaderState
    private weak var host: PDFReadAloudHost?
    private let document: PDFDocument
    private let reopen: @Sendable () -> PDFDocument?
    private var controller: ReadAloudController?
    private let reader: TextReader
    /// Keeps the sentence being read with the PDF's place.
    private weak var model: PDFReaderModel?

    /// What each sentence handed to the voice is, by its mark: where it
    /// starts in the stream, and the runs of page text it is made of.
    private var sentences: [String: (start: Int, runs: [PDFReadAloudText.Run])] = [:]
    private var nextMark = 0
    /// Bumped by every start and stop, so text read for an earlier start is
    /// dropped.
    private var generation = 0
    /// Whether the page follows the voice; off once the reader moves the
    /// page themselves, until the next start (`holdReadAloudPage`).
    private var following = true
    /// Where the selection began when Read Aloud from Here was chosen, until
    /// reading starts from it.
    private var selectionStart: (page: Int, offset: Int)?
    #if DEBUG
    /// Logs the first sentence of the next reading, for checks.
    private var logFirstSentence = false
    #endif

    init(model: PDFReaderModel, host: PDFReadAloudHost) {
        state = model.state
        document = model.document
        reopen = model.reopen
        self.host = host
        self.model = model
        reader = TextReader(pageCount: model.pageCount)
    }

    // MARK: - ReadAloudSource

    var canReadAloud: Bool { document.pageCount > 0 }

    /// The language of the PDF's text (PDFs seldom say), from the page on
    /// screen.
    var readAloudLanguage: String {
        let page = host?.readAloudStartPage ?? 0
        return SpeechEngineChooser.language(book: nil, text: document.page(at: page)?.string)
    }

    func noteReadAloudSelection() {
        selectionStart = host?.readAloudSelectionStart
        host?.readAloudClearSelection()
    }

    func startReadAloud(engine: SpeechEngine, fromSelection: Bool) {
        let picked = fromSelection ? selectionStart : nil
        selectionStart = nil
        stopReadAloud()
        generation += 1
        following = true
        sentences.removeAll()
        #if DEBUG
        logFirstSentence = true
        #endif
        let controller = ReadAloudController(engine: engine, language: readAloudLanguage)
        controller.onPhase = { [weak self] phase in
            self?.state.readAloud = phase
            if phase == .off { self?.ended() }
        }
        controller.requestNext = { [weak self] in self?.readMore() }
        controller.onNothingToRead = { [weak self] in self?.state.readAloudFoundNoText += 1 }
        controller.onPageWithoutWords = { [weak self] in self?.state.readAloudPassedPageWithoutWords += 1 }
        controller.mark = { [weak self] mark in self?.sentenceStarted(mark) }
        controller.markWord = { [weak self] mark, start, length in self?.wordStarted(mark, start: start, length: length) }
        // A page with no words (a picture-book page, a cover): shown, and
        // stayed on a moment, before reading goes on (`pictureLinger`).
        controller.showPicture = { [weak self] mark, answer in
            guard let self, self.following, let page = Self.picturePage(mark) else { return answer(false) }
            self.host?.readAloudUnderline([])
            self.host?.readAloudShow(page: page)
            answer(true)
        }
        controller.onSleepTimerDone = { [weak self] in self?.state.sleepTimer = nil }
        self.controller = controller
        controller.start()
        state.readAloud = .starting
        // From the sentence the selection begins in (Read Aloud from Here);
        // else from the sentence read last, if it begins on a page on screen
        // (else the first page's top).
        let resume = picked ?? model?.readAloudPlace.flatMap(PDFReadAloud.place)
            .flatMap { place in (host?.readAloudVisiblePages ?? []).contains(place.page) ? place : nil }
        reader.begin(at: picked?.page ?? host?.readAloudStartPage ?? 0, resumeAt: resume, reopen: reopen)
        readMore()
    }

    func pauseReadAloud() { controller?.pause() }
    func skipReadAloud(by delta: Int) { controller?.skipParagraph(by: delta) }

    /// The reader moved the page: no turning back to the sentence still
    /// being read (until reading starts again from their page).
    func holdReadAloudPage() {
        following = false
        host?.readAloudUnderline([])
    }
    func resumeReadAloud() { controller?.resume() }
    func changeReadAloudSpeed(_ speed: Double) { controller?.changeSpeed(speed) }
    func setReadAloudSleep(at time: Date?, atChapterEnd: Bool) { controller?.setSleep(at: time, atChapterEnd: atChapterEnd) }
    func stopReadAloud() { controller?.stop() }

    private func ended() {
        controller = nil
        generation += 1
        state.readAloud = .off
        host?.readAloudUnderline([])
    }

    // MARK: - Text for the voice

    /// The next sentences, read in the background, handed to the voice.
    private func readMore() {
        let generation = self.generation
        reader.next { [weak self] batch in
            guard let self, generation == self.generation, let controller = self.controller else { return }
            let marked = batch.items.map { item -> ReadAloudSentence in
                switch item {
                case .picture(let page):
                    return ReadAloudSentence(mark: "p\(page)", text: "", isPicture: true)
                case .sentence(let sentence):
                    let mark = "s\(self.nextMark)"
                    self.nextMark += 1
                    let runs = batch.runs(for: sentence)
                    self.sentences[mark] = (sentence.start, runs)
                    // Its chapter: the outline entry its first words' page
                    // falls under (for the sleep timer's End of Chapter).
                    let chapter = runs.first.flatMap { self.model?.chapterName(ofPage: $0.page) }
                    return ReadAloudSentence(mark: mark, text: sentence.text, chapter: chapter)
                }
            }
            #if DEBUG
            // Testing only (the text never goes in the diagnostics): where
            // reading begins.
            if self.logFirstSentence, let first = marked.first(where: { !$0.isPicture }) {
                self.logFirstSentence = false
                log.notice("step result: reads from: \(String(first.text.prefix(60)), privacy: .public)")
            }
            #endif
            controller.receive(ReadAloudBlock(language: nil, sentences: marked, isParagraph: false))
            if batch.atEnd { controller.endReached() }
        }
    }

    /// A kept read-aloud place ("12:340": page index 12, offset 340 in its
    /// text).
    nonisolated static func place(_ text: String) -> (page: Int, offset: Int)? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let page = Int(parts[0]), let offset = Int(parts[1]), page >= 0, offset >= 0 else { return nil }
        return (page, offset)
    }

    /// Where a selection begins: its first page (in the document's order),
    /// and the offset in that page's text, as the read-aloud text counts it
    /// (`PDFPage.string`). Nil for an empty selection.
    static func start(of selection: PDFSelection, in document: PDFDocument) -> (page: Int, offset: Int)? {
        let first = selection.pages
            .map { (page: $0, index: document.index(for: $0)) }
            .filter { $0.index != NSNotFound }
            .min { $0.index < $1.index }
        guard let first else { return nil }
        // The selection's first range on that page (several when it is made
        // of lines in more than one column).
        let ranges = (0..<selection.numberOfTextRanges(on: first.page))
            .map { selection.range(at: $0, on: first.page) }
            .filter { $0.location != NSNotFound }
        guard let location = ranges.map(\.location).min() else { return nil }
        return (first.index, location)
    }

    /// The page of a picture's mark ("p12": page index 12).
    nonisolated static func picturePage(_ mark: String) -> Int? {
        mark.hasPrefix("p") ? Int(mark.dropFirst()) : nil
    }

    // MARK: - The voice's progress on the page

    /// A sentence is starting: its page is shown. (The underline waits for
    /// its first word.)
    private func sentenceStarted(_ mark: String) {
        guard following, let sentence = sentences[mark] else { return }
        if let first = PDFReadAloudText.ranges(in: sentence.runs, start: sentence.start, length: 1).first {
            host?.readAloudShow(page: first.page)
            model?.noteReadAloudPlace("\(first.page):\(first.range.location)")
        }
        // Sentences already spoken are forgotten.
        if let number = Int(mark.dropFirst()) { sentences.removeValue(forKey: "s\(number - 40)") }
    }

    /// A word is starting: it is underlined, on whichever page it is.
    private func wordStarted(_ mark: String, start: Int, length: Int) {
        guard following, let sentence = sentences[mark] else { return }
        let ranges = PDFReadAloudText.ranges(in: sentence.runs, start: sentence.start + start, length: length)
        guard let first = ranges.first else { return }
        host?.readAloudShow(page: first.page)
        host?.readAloudUnderline(ranges)
    }

    // MARK: - Debug

    /// The first sentences read aloud from `page`, joined by " | ", for the
    /// corpus checks (headers and page numbers must not be in it).
    static func preview(of document: PDFDocument, from page: Int = 0, count: Int = 4) -> String {
        var text = PDFReadAloudText(firstPage: page)
        var found: [String] = []
        var index = page
        while found.count < count, index < document.pageCount {
            let edges = PDFReadAloudText.repeatedEdgeLines(
                PDFReadAloudText.edgeWindow(around: index, pageCount: document.pageCount).map { document.page(at: $0)?.string ?? "" })
            text.addPage(document.page(at: index)?.string ?? "", edgeLines: edges)
            index += 1
            found += text.takeSentences(atEnd: index == document.pageCount).map(\.text)
        }
        return found.prefix(count).joined(separator: " | ")
    }
}

/// Reads a PDF's text a batch of sentences at a time, on its own queue,
/// from a copy of the document. Its state is touched only on that queue.
private final class TextReader: @unchecked Sendable {
    /// What is read, in order: sentences, and pages with no words on
    /// them (shown a moment each, as on a picture book's pictures).
    enum Item {
        case sentence(PDFReadAloudText.Sentence)
        case picture(Int)
    }

    struct Batch {
        var items: [Item]
        var allRuns: [PDFReadAloudText.Run]
        var atEnd: Bool

        /// The runs a sentence is made of.
        func runs(for sentence: PDFReadAloudText.Sentence) -> [PDFReadAloudText.Run] {
            let end = sentence.start + sentence.length
            return allRuns.filter { $0.stream < end && $0.stream + $0.length > sentence.start }
        }
    }

    /// Sentences handed over at a time: about a page or two.
    static let batchSize = 20

    private let queue = DispatchQueue(label: "org.platenreader.pdf-read-aloud", qos: .userInitiated)
    private let pageCount: Int
    private var document: PDFDocument?
    private var text = PDFReadAloudText(firstPage: 0)
    private var pageTexts: [Int: String] = [:]
    private var startOffset: Int?
    private var startPage = 0
    /// Reading starts at this offset in `startPage`'s text (a sentence
    /// read before), rather than at its top.
    private var resumeOffset: Int?
    private var finished = false

    init(pageCount: Int) {
        self.pageCount = pageCount
    }

    /// Starts again from the beginning of `page` (and the sentence that runs
    /// onto it from the page before), or from `resumeAt`, a sentence's start
    /// on a page on screen.
    func begin(at page: Int, resumeAt: (page: Int, offset: Int)? = nil,
               reopen: @escaping @Sendable () -> PDFDocument?) {
        queue.async {
            if self.document == nil { self.document = reopen() }
            self.startPage = resumeAt?.page ?? page
            self.resumeOffset = resumeAt?.offset
            self.text = PDFReadAloudText(firstPage: max(0, min(page, self.startPage) - 1))
            self.startOffset = nil
            self.finished = false
        }
    }

    /// The next batch, delivered on the main thread.
    func next(_ deliver: @escaping @MainActor (Batch) -> Void) {
        queue.async {
            let batch = self.readBatch()
            DispatchQueue.main.async { MainActor.assumeIsolated { deliver(batch) } }
        }
    }

    private func pageText(_ index: Int) -> String {
        if let cached = pageTexts[index] { return cached }
        let string = document?.page(at: index)?.string ?? ""
        pageTexts[index] = string
        // A few hundred pages' text kept at most.
        if pageTexts.count > 400, let far = pageTexts.keys.max(by: { abs($0 - index) < abs($1 - index) }) {
            pageTexts.removeValue(forKey: far)
        }
        return string
    }

    /// Where reading starts in the stream: `startPage`'s top, or the
    /// sentence on it read before (`resumeOffset`).
    private func startStreamOffset() -> Int? {
        if let resumeOffset,
           let run = text.runs.first(where: { $0.page == startPage && $0.pageOffset + $0.length > resumeOffset }) {
            return run.stream + max(0, resumeOffset - run.pageOffset)
        }
        return text.streamOffset(ofPage: startPage)
    }

    private func readBatch() -> Batch {
        var sentences: [PDFReadAloudText.Sentence] = []
        var items: [Item] = []
        guard !finished, document != nil else { return Batch(items: [], allRuns: [], atEnd: true) }
        // Sentences taken so far, from the page reading starts on.
        func take(atEnd: Bool) {
            var taken = text.takeSentences(atEnd: atEnd)
            if let startOffset { taken = PDFReadAloudText.startingAt(taken, streamOffset: startOffset) } else { taken = [] }
            sentences += taken
            items += taken.map { .sentence($0) }
        }
        while sentences.count < Self.batchSize {
            let atEnd = text.nextPage >= pageCount
            if !atEnd {
                let index = text.nextPage
                let around = PDFReadAloudText.edgeWindow(around: index, pageCount: pageCount).map(pageText)
                let edges = PDFReadAloudText.repeatedEdgeLines(around)
                let words = PDFReadAloudText.pageHasWords(pageText(index), edgeLines: edges)
                // A page with no words, from where reading starts: what was
                // read before it is finished first (the page is a break),
                // then the page is shown a moment. Reading started on one
                // turns a page at a time to the first words, rather than
                // sitting on it until the voice reaches them (reported on
                // an iPhone, 29 Nov 2026).
                if !words, index >= startPage {
                    if startOffset == nil { startOffset = startStreamOffset() }
                    take(atEnd: true)
                    items.append(.picture(index))
                }
                text.addPage(pageText(index), edgeLines: edges)
                if startOffset == nil, index >= startPage { startOffset = startStreamOffset() }
            }
            take(atEnd: text.nextPage >= pageCount)
            if atEnd {
                finished = true
                break
            }
            // A run of pictures (a scanned book) is handed over a few at a
            // time, as sentences are.
            if items.count >= Self.batchSize { break }
        }
        // Only the runs these sentences are made of go back.
        let from = sentences.first?.start ?? Int.max
        return Batch(items: items, allRuns: text.runs.filter { $0.stream + $0.length > from }, atEnd: finished)
    }
}
