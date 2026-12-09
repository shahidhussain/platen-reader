import XCTest

/// Tests of the natural voice's text side (Shared/Kokoro): words into
/// Kokoro's symbols and numbers, without the model.
final class KokoroTextTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("KokoroTextTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A tiny pack: two words in Misaki's lexicons, a few in CMUdict,
        // and the symbols Kokoro knows.
        let gold = #"{"hello": "həlˈO", "world": "wˈɜɹld", "the": "ðə", "read": {"ADJ": "ɹˈɛd", "DEFAULT": "ɹˈid", "VBD": "ɹˈɛd", "VBN": "ɹˈɛd", "VBP": "ɹˈɛd"}}"#
        let goldGB = #"{"hello": "həlˈQ", "world": "wˈɜːld", "the": "ðə"}"#
        for (name, json) in [("us_gold", gold), ("gb_gold", goldGB), ("us_silver", "{}"), ("gb_silver", "{}")] {
            try json.write(to: folder.appendingPathComponent("\(name).json"), atomically: true, encoding: .utf8)
        }
        try """
        ;;; a comment
        quixote K IY0 HH OW1 T IY0
        quixote(2) K W IH1 K S AH0 T
        harbour HH AA1 R B ER0
        walk W AO1 K
        """.write(to: folder.appendingPathComponent("cmudict.dict"), atomically: true, encoding: .utf8)
        let symbols = Set("həlˈOwɜɹdðəQːkiItɪsʌbɑɔWAYuæɛʊŋɡʃʒʤʧθvzjmnpfˌᵻ ,.!?")
        let vocab = Dictionary(uniqueKeysWithValues: symbols.enumerated().map { (String($0.element), $0.offset + 1) })
        let config = try JSONSerialization.data(withJSONObject: ["vocab": vocab])
        try config.write(to: folder.appendingPathComponent("config.json"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testCMUSoundsBecomeKokorosSymbols() {
        XCTAssertEqual(KokoroFallback.symbols("HH AH0 L OW1", british: false), "həlˈO")
        XCTAssertEqual(KokoroFallback.symbols("W AO1 K", british: false), "wˈɔk")
        // British: "go" is Q, long vowels marked, and no R before a consonant.
        XCTAssertEqual(KokoroFallback.symbols("HH AA1 R B ER0", british: true), "hˈɑːbə")
        XCTAssertEqual(KokoroFallback.symbols("G OW1", british: true), "ɡˈQ")
        XCTAssertEqual(KokoroFallback.symbols("R EH1 D", british: true), "ɹˈɛd")
    }

    func testTheFallbackUsesTheDictionaryThenEndingsThenSpellsAcronyms() {
        let fallback = KokoroFallback(dictionary: folder.appendingPathComponent("cmudict.dict"), british: false)
        XCTAssertEqual(fallback.pronounce("Quixote").0, "kihˈOti", "the first pronunciation, not the (2)")
        XCTAssertEqual(fallback.pronounce("walking").0, "wˈɔkɪŋ")
        XCTAssertEqual(fallback.pronounce("walked").0, "wˈɔkd")
        XCTAssertEqual(fallback.pronounce("BBC").0, "bˈi bˈi sˈi")
        XCTAssertNotNil(fallback.pronounce("Zxqwv").0, "an unknown word is still said, by the spelling rules")
        XCTAssertNil(fallback.pronounce("~").0, "nothing to say without letters")
    }

    /// Words no dictionary has are said by English spelling rules, as a
    /// reader would guess them (the reader asked: never left out).
    func testUnknownNamesAreSaidByTheSpellingRules() {
        XCTAssertEqual(KokoroLetterRules.arpabet("Grubach"), "G R UW1 B AA0 K")
        XCTAssertEqual(KokoroLetterRules.arpabet("Feckle"), "F EH1 K AH0 L")
        XCTAssertEqual(KokoroLetterRules.arpabet("Grannitt"), "G R AE1 N IH0 T")
        XCTAssertEqual(KokoroLetterRules.arpabet("Dorchin"), "D AO1 R CH IH0 N")
        XCTAssertNil(KokoroLetterRules.arpabet("1234"))
    }

    /// Accents, the other spelling, possessives and compounds find the
    /// dictionary before the rules are needed.
    func testTheDictionaryIsTriedInOtherForms() {
        let fallback = KokoroFallback(dictionary: folder.appendingPathComponent("cmudict.dict"), british: false)
        XCTAssertEqual(fallback.arpabet(for: "Wálk"), "W AO1 K", "accents folded")
        XCTAssertEqual(fallback.arpabet(for: "harbor"), "HH AA1 R B ER0", "American spelling of a British entry")
        XCTAssertEqual(fallback.arpabet(for: "Quixote’s"), "K IY0 HH OW1 T IY0 Z", "a possessive, with a curly apostrophe")
        XCTAssertEqual(fallback.arpabet(for: "walkharbour"), "W AO1 K HH AA2 R B ER0", "two known words")
    }

    func testTheTokenizerWrapsInZerosAndDropsUnknownSymbols() {
        let tokenizer = KokoroTokenizer(vocab: ["h": 50, "ə": 83, "❓": 1])
        XCTAssertEqual(tokenizer.encode("hə"), [0, 50, 83, 0])
        XCTAssertEqual(tokenizer.encode("h?ə"), [0, 50, 83, 0])
    }

    func testLongSentencesAreSplitAtPausesWithinTheLimit() {
        let text = String(repeating: "abc ", count: 30) + "def, " + String(repeating: "ghi ", count: 30)
        let pieces = KokoroText.split(text, limit: 140)
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 140 + KokoroText.pieceSlack })
        XCTAssertTrue(pieces[0].hasSuffix("def,"), "split at the comma, the last pause before the limit")
        XCTAssertEqual(pieces.joined(separator: " ").filter { !$0.isWhitespace }, text.filter { !$0.isWhitespace })
    }

    func testMisakiReadsFromThePackAndFallsBackToTheDictionary() throws {
        let american = try XCTUnwrap(KokoroText(pack: folder, british: false))
        let phonemes = american.phonemes("Hello world, walk.")
        XCTAssertTrue(phonemes.contains("həlˈO"), phonemes)
        XCTAssertTrue(phonemes.contains("wˈɜɹld"), phonemes)
        XCTAssertTrue(phonemes.contains("wˈɔk"), "walk comes from CMUdict: \(phonemes)")
        let british = try XCTUnwrap(KokoroText(pack: folder, british: true))
        XCTAssertTrue(british.phonemes("Hello").contains("həlˈQ"))
        let tokens = american.tokens("Hello world.")
        XCTAssertEqual(tokens.count, 1)
        XCTAssertEqual(tokens[0].first, 0)
        XCTAssertEqual(tokens[0].last, 0)
    }

    /// "a" is the article ("ɐ", "uh"), not the letter's name ("ˈA"), even
    /// when Apple's tagger gives it no word class (as on an iPhone).
    func testTheArticleASoundsLikeUh() throws {
        let text = try XCTUnwrap(KokoroText(pack: folder, british: false))
        XCTAssertEqual(text.phonemes("A hello."), "ɐ həlˈO.")
        XCTAssertTrue(text.phonemes("hello a world").contains("ɐ wˈɜɹld"))
    }

    /// "read" is "red" in the past and "reed" in the present, as the words
    /// around it say (`KokoroTense`; the reader heard "reed" for both,
    /// 9 Dec 2026).
    func testReadIsSaidByItsTense() throws {
        let text = try XCTUnwrap(KokoroText(pack: folder, british: false))
        XCTAssertTrue(text.phonemes("She read the world.").contains("ɹˈɛd"))
        XCTAssertTrue(text.phonemes("I have read the world.").contains("ɹˈɛd"))
        XCTAssertTrue(text.phonemes("I want to read the world.").contains("ɹˈid"))
        XCTAssertTrue(text.phonemes("Read the world.").contains("ɹˈid"))
    }

    /// Numbers from 21 to 29 keep their "twenty" ("23 July" was said "3
    /// July": the tens had no twenty, 9 Dec 2026), and millions are not
    /// thousands of thousands.
    func testNumbersInWords() {
        let words = EnglishNum2Word()
        XCTAssertEqual(words.convert(Decimal(23)), "twenty-three")
        XCTAssertEqual(words.convert(Decimal(20)), "twenty")
        XCTAssertEqual(words.convert(Decimal(129)), "one hundred and twenty-nine")
        XCTAssertEqual(words.convert(Decimal(2_500_000)), "two million, five hundred thousand")
        XCTAssertEqual(words.convert(Decimal(1914), to: .year), "nineteen fourteen")
    }

    /// A day beside a month's name is said as a date ("twenty-third"), as
    /// Apple's voices say it; other numbers are left as they are.
    func testDatesAreSaidAsOrdinals() {
        XCTAssertEqual(KokoroText.spoken("On 23 July we met.").text, "On 23rd July we met.")
        XCTAssertEqual(KokoroText.spoken("July 23, 1914.").text, "July 23rd, 1914.")
        XCTAssertEqual(KokoroText.spoken("1 Jan. and 2 March, 11 May, 22 Sept").text, "1st Jan. and 2nd March, 11th May, 22nd Sept")
        XCTAssertEqual(KokoroText.spoken("the 23rd July").text, "the 23rd July", "already an ordinal")
        XCTAssertEqual(KokoroText.spoken("in July 2024, 23 apples").text, "in July 2024, 23 apples", "a year, and a plain number")
        let spoken = KokoroText.spoken("Met 3 May.")
        XCTAssertEqual(spoken.text, "Met 3rd May.")
        XCTAssertEqual(spoken.origin.count, spoken.text.utf16.count)
        XCTAssertEqual(Array(spoken.origin[4...6]), [4, 4, 4], "the ending belongs to the day, for the underline")
    }

    /// A hyphen inside a word ("hello-world") joins its parts with a plain
    /// word gap, not the long pause of a dash ("—"), which the reader heard
    /// at every hyphenated word (24 Nov 2026). A real dash keeps its pause.
    func testAHyphenInAWordIsNoPause() throws {
        let text = try XCTUnwrap(KokoroText(pack: folder, british: false))
        let joined = text.phonemes("hello-world")
        XCTAssertFalse(joined.contains("—"), joined)
        XCTAssertTrue(joined.contains("həlˈO wˈɜɹld"), joined)
        XCTAssertTrue(text.phonemes("hello — world").contains("—"))
    }

    /// Each word's place in the sentence, and the token its sounds start
    /// at, for the underline: punctuation is no word, and the places count
    /// UTF-16 units, as the page does.
    func testPiecesKnowWhereTheirWordsAre() throws {
        let text = try XCTUnwrap(KokoroText(pack: folder, british: false))
        let sentence = "“Hello,” world."
        let pieces = text.pieces(sentence)
        XCTAssertEqual(pieces.count, 1)
        let words = pieces[0].words.map { (sentence as NSString).substring(with: $0.range) }
        XCTAssertEqual(words, ["Hello", "world"])
        // "Hello" starts at the first token after the 0; "world" after
        // "həlˈO", its comma and space (the quotation marks are not sounds).
        XCTAssertEqual(pieces[0].words.first?.token, 1)
        let world = try XCTUnwrap(pieces[0].words.last?.token)
        let config = try XCTUnwrap(KokoroTokenizer(configURL: folder.appendingPathComponent("config.json")))
        XCTAssertEqual(pieces[0].tokens[world], config.id("w"))
    }

    func testALongSentenceIsReadInPiecesThatKeepTheirWords() throws {
        let text = try XCTUnwrap(KokoroText(pack: folder, british: false))
        let sentence = Array(repeating: "hello world", count: 20).joined(separator: ", ") + "."
        let pieces = text.pieces(sentence)
        XCTAssertGreaterThan(pieces.count, 1)
        XCTAssertTrue(pieces.allSatisfy { $0.tokens.count <= KokoroText.pieceSymbols + KokoroText.pieceSlack + 2 })
        XCTAssertEqual(pieces.map(\.words.count).reduce(0, +), 40, "every word in exactly one piece")
    }

    /// A curly apostrophe (weren’t) is read as a straight one: Misaki took
    /// it for a word of its own, with a space after it, so a small pause
    /// followed every such word (the reader heard them, 25 Nov 2026). The
    /// underline still finds the word as the page has it.
    func testACurlyApostropheIsNoPause() throws {
        let text = try XCTUnwrap(KokoroText(pack: folder, british: false))
        let curly = text.phonemes("hello\u{2019}s world")
        XCTAssertFalse(curly.contains("  "), curly)
        XCTAssertEqual(curly, text.phonemes("hello's world"))
        let sentence = "hello\u{2019}s world."
        let words = text.pieces(sentence).flatMap(\.words).map { (sentence as NSString).substring(with: $0.range) }
        XCTAssertEqual(words, ["hello\u{2019}s", "world"])
    }

    /// "%" is said ("20 percent"); Misaki left it out. Each unit of the text
    /// Misaki is given knows where in the sentence it came from.
    func testPercentIsSaid() {
        XCTAssertEqual(KokoroText.spoken("20% of it").text, "20 percent of it")
        XCTAssertEqual(KokoroText.spoken("a 5 % rise").text, "a 5 percent rise")
        XCTAssertEqual(KokoroText.spoken("all 100%.").text, "all 100 percent.")
        let spoken = KokoroText.spoken("1%x")
        XCTAssertEqual(spoken.text, "1 percent x")
        XCTAssertEqual(spoken.origin, [0] + Array(repeating: 1, count: 9) + [2])
    }

    /// A sentence just over the limit is read in one piece, and one that
    /// must be split between words is not split after "a" or "the" (it
    /// left the voice hanging on the "a" of "promote a mutation").
    func testSplitsAreNotMadeAfterJoiningWords() {
        let short = [Character](repeating: "x", count: KokoroText.pieceSymbols + 10)
        XCTAssertEqual(KokoroText.splitRanges(short, limit: KokoroText.pieceSymbols).count, 1)
        // "aaaa b cccc…": the space after "b" (index 6) is to be avoided.
        let symbols = Array("aaaa b " + String(repeating: "c", count: 60))
        let pieces = KokoroText.splitRanges(symbols, limit: 10, avoiding: [6])
        XCTAssertEqual(pieces.first.map { String(symbols[$0]) }, "aaaa")
    }

    /// Pieces of one sentence are joined without the long silence Kokoro
    /// leaves at each end of a piece (over a second, heard mid-sentence):
    /// a short pause after punctuation, a word's gap between words, the
    /// sentence's own silence kept at its two ends, and each word moved
    /// with its sound.
    func testPiecesAreJoinedWithoutTheirLongSilence() {
        let quiet = { (n: Int) in [Float](repeating: 0, count: n) }
        let loud = { (n: Int) in [Float](repeating: 0.5, count: n) }
        let first = quiet(9600) + loud(24000) + quiet(14400)
        let second = quiet(9600) + loud(12000) + quiet(14400)
        let range = NSRange(location: 0, length: 1)
        let joined = KokoroPiece.join([
            (first, [(9600, range)], false),
            (second, [(9600, range)], true),
        ])
        let expected = 9600 + 24000 + KokoroPiece.wordGap + KokoroPiece.leadKept + 12000 + 14400
        XCTAssertEqual(joined.samples.count, expected)
        XCTAssertEqual(joined.words.map(\.sample), [9600, 9600 + 24000 + KokoroPiece.wordGap + KokoroPiece.leadKept])
        // After punctuation, a longer pause.
        let atComma = KokoroPiece.join([(first, [], true), (second, [], true)])
        XCTAssertEqual(atComma.samples.count - joined.samples.count, KokoroPiece.pauseGap - KokoroPiece.wordGap)
    }

    /// Words begin where Kokoro's durations put their first sound: a
    /// duration frame is 600 samples, and the 0 at the start has one too.
    func testWordsBeginAtTheirFirstSoundsFrame() {
        let piece = KokoroPiece(tokens: [0, 5, 6, 1, 7, 0],
                                words: [.init(token: 1, range: NSRange(location: 0, length: 2)),
                                        .init(token: 4, range: NSRange(location: 3, length: 1))])
        let starts = piece.wordStarts(durations: [2, 3, 4, 1, 5, 2], samplesPerFrame: 600)
        XCTAssertEqual(starts.map(\.sample), [2 * 600, (2 + 3 + 4 + 1) * 600])
        XCTAssertEqual(starts.map(\.range), [NSRange(location: 0, length: 2), NSRange(location: 3, length: 1)])
    }
}
