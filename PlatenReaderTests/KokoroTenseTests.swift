import NaturalLanguage
import XCTest

/// "read" and the like: past ("red") or present ("reed") from the words
/// around it (`KokoroTense`), with Apple's own tagger as the natural voice
/// uses it.
final class KokoroTenseTests: XCTestCase {
    /// The Penn tag chosen for the first "read" (or "wound") in `sentence`:
    /// "VBD" or "VBN" for the past, nil for the present.
    private func tense(_ sentence: String, word: String = "read") -> String? {
        let tagger = NLTagger(tagSchemes: [.nameTypeOrLexicalClass])
        tagger.string = sentence
        tagger.setLanguage(.english, range: sentence.startIndex..<sentence.endIndex)
        var words: [(text: String, tag: NLTag?)] = []
        tagger.enumerateTags(in: sentence.startIndex..<sentence.endIndex, unit: .word,
                             scheme: .nameTypeOrLexicalClass, options: [.omitWhitespace]) { tag, range in
            words.append((String(sentence[range]), tag))
            return true
        }
        guard let index = words.firstIndex(where: { $0.text.lowercased() == word }) else {
            XCTFail("no \(word) in \(sentence)")
            return nil
        }
        return KokoroTense.pennTag(at: index, in: words)
    }

    private var englishTagsAvailable: Bool {
        NLTagger.availableTagSchemes(for: .word, language: .english).contains(.lexicalClass)
    }

    func testThePast() throws {
        try XCTSkipUnless(englishTagsAvailable, "no English word classes on this machine")
        XCTAssertEqual(tense("She read the letter twice."), "VBD", "she read: the present is reads")
        XCTAssertEqual(tense("Mary read the note."), "VBD")
        XCTAssertEqual(tense("Mary sat down and read the note."), "VBD", "as the verb before")
        XCTAssertEqual(tense("I read the papers, then I slept."), "VBD", "the sentence is past")
        XCTAssertEqual(tense("\u{201C}I read it yesterday,\u{201D} she said."), "VBD")
        XCTAssertEqual(tense("He wound the clock.", word: "wound"), "VBD")
    }

    func testThePastParticiple() throws {
        try XCTSkipUnless(englishTagsAvailable, "no English word classes on this machine")
        XCTAssertEqual(tense("I have read that book."), "VBN")
        XCTAssertEqual(tense("I had already read it."), "VBN", "past an adverb")
        XCTAssertEqual(tense("The book was read aloud."), "VBN")
        XCTAssertEqual(tense("Have you read it?"), "VBN", "a question")
        XCTAssertEqual(tense("I'd read it before."), "VBN")
    }

    func testThePresent() throws {
        try XCTSkipUnless(englishTagsAvailable, "no English word classes on this machine")
        XCTAssertNil(tense("He wants to read it."))
        XCTAssertNil(tense("I didn't read it."), "did, past n't")
        XCTAssertNil(tense("We can't read this."))
        XCTAssertNil(tense("You'll read it tomorrow."))
        XCTAssertNil(tense("Did they read it?"), "a question")
        XCTAssertNil(tense("Read the instructions."), "an order")
        XCTAssertNil(tense("Let him read it."))
        XCTAssertNil(tense("You can take them with you and read them on the train."), "as the verb before")
        XCTAssertNil(tense("\u{201C}I read every night now,\u{201D} she said."), "the quotation's own tense")
    }

    func testOnlyVerbsAreChanged() {
        // "a good read": a noun keeps the lexicon's own choice.
        XCTAssertNil(KokoroTense.pennTag(at: 1, in: [("a", .determiner), ("read", .noun)]))
        XCTAssertNil(KokoroTense.pennTag(at: 1, in: [("she", .pronoun), ("walked", .verb)]))
    }
}
