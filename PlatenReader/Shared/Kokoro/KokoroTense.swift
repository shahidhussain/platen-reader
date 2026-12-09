import NaturalLanguage

/// Past or present, for the verbs spelt the same in both but said
/// differently: "read" ("I read it yesterday", red; "I will read it", reed).
///
/// Misaki's lexicons know both sounds, by Penn Treebank tag (VBD and VBN for
/// the past), but Apple's tagger, which Platen uses in place of spaCy, says
/// only "verb", never which tense, so "read" was always "reed" (the reader
/// heard it, 9 Dec 2026). This looks at the words around it instead, as a
/// reader would: what comes just before ("to read", "had read", "was read",
/// "she read"), and else the tense of the rest of the sentence. A guess, but
/// a book's usual one: narration in the past, so a subject with nothing to
/// say otherwise ("They read the letter") is taken as past.
enum KokoroTense {
    /// Verbs whose past is spelt as the present (the lexicons have both).
    static let sameSpelling: Set<String> = ["read", "reread", "misread", "proofread", "lipread"]
    /// Verbs that are only ever past when they are verbs: "wound" (of wind;
    /// the noun is "woond").
    static let pastOnly: Set<String> = ["wound"]

    /// The Penn tag to look the word at `index` up by ("VBD", "VBN"), or nil
    /// to leave it to the lexicon's usual choice (the present, for "read").
    /// `words` is the sentence: each word's text and Apple's tag.
    static func pennTag(at index: Int, in words: [(text: String, tag: NLTag?)]) -> String? {
        let word = normalised(words[index].text)
        guard words[index].tag == .verb else { return nil }
        if pastOnly.contains(word) { return "VBD" }
        guard sameSpelling.contains(word) else { return nil }

        // The word before, passing over adverbs and "not" ("had already
        // read", "didn't read": "did" "n't" "read").
        guard let before = previousWord(before: index, in: words) else {
            return nil // the start of a sentence: an order ("Read this.")
        }
        let prev = normalised(words[before].text)
        if presentBefore.contains(prev) { return nil }
        if perfectBefore.contains(prev) || passiveBefore.contains(prev) { return "VBN" }
        if objectPronouns.contains(prev) { return nil } // "let him read"
        if joining.contains(prev) {
            // "sat down and read": as the verb before it.
            if let tense = tenseOfVerb(before: before, in: words) { return tense ? "VBD" : nil }
            return sentenceTense(around: index, in: words) == false ? nil : "VBD"
        }
        if isSubject(words[before]) {
            // A question: "Have you read it?", "Did they read it?"
            if let aux = previousWord(before: before, in: words) {
                let a = normalised(words[aux].text)
                if perfectBefore.contains(a) || passiveBefore.contains(a) { return "VBN" }
                if presentBefore.contains(a) { return nil }
            }
            // "She read" (the present would be "reads").
            if thirdPersonSingular.contains(prev) || isSingularNoun(words[before]) { return "VBD" }
            // "I read", "they read": the rest of the sentence says; else past.
            return sentenceTense(around: index, in: words) == false ? nil : "VBD"
        }
        return sentenceTense(around: index, in: words) == true ? "VBD" : nil
    }

    // MARK: - The words that decide

    /// Before these the verb is the present (its plain form).
    static let presentBefore: Set<String> = [
        "to", "will", "would", "shall", "should", "can", "could", "may", "might", "must",
        "do", "does", "did", "'ll", "ca", "wo", "let", "lets", "please", "cannot", "and/or",
    ]
    /// Before these it is the past participle ("had read").
    static let perfectBefore: Set<String> = ["have", "has", "had", "having", "'ve", "'d"]
    /// … or the passive ("was read aloud", "got read").
    static let passiveBefore: Set<String> = [
        "am", "is", "are", "was", "were", "be", "been", "being", "'s", "'re", "'m",
        "get", "gets", "got", "gotten", "getting",
    ]
    static let objectPronouns: Set<String> = ["me", "him", "her", "us", "them"]
    static let thirdPersonSingular: Set<String> = [
        "he", "she", "it", "this", "one", "someone", "somebody",
        "everyone", "everybody", "anyone", "anybody", "nobody", "noone",
    ]
    static let subjectPronouns: Set<String> = Set(["i", "you", "we", "they"]).union(thirdPersonSingular)
    static let joining: Set<String> = ["and", "or", "but", "nor", "then"]
    static let passedOver: Set<String> = ["not", "n't", "never"]

    /// Past forms common in narration that do not end in "-ed".
    static let irregularPast: Set<String> = [
        "was", "were", "had", "did", "said", "went", "came", "saw", "took", "made", "got",
        "knew", "thought", "told", "felt", "found", "gave", "left", "began", "kept", "held",
        "stood", "sat", "ran", "brought", "bought", "heard", "meant", "met", "paid", "sent",
        "spoke", "wrote", "slept", "woke", "lay", "rose", "fell", "grew", "drew", "threw",
        "wore", "tore", "broke", "chose", "drove", "ate", "drank", "sang", "swam", "won",
        "lost", "led", "fed", "fled", "caught", "taught", "fought", "sought", "could",
    ]
    static let pastTimeWords: Set<String> = ["yesterday", "ago", "earlier", "formerly"]
    static let presentWords: Set<String> = [
        "is", "are", "am", "does", "'re", "'m", "says", "tomorrow", "now", "nowadays", "tonight",
    ]

    // MARK: - Helpers

    static func normalised(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
    }

    /// The nearest word before `index` that is not an adverb or "not";
    /// nil at the sentence's start or a break in it (a comma, a quotation
    /// mark).
    static func previousWord(before index: Int, in words: [(text: String, tag: NLTag?)]) -> Int? {
        var j = index - 1
        while j >= 0 {
            let w = words[j]
            if isBreak(w) { return nil }
            if w.tag == .adverb || passedOver.contains(normalised(w.text)) { j -= 1; continue }
            return j
        }
        return nil
    }

    static func isBreak(_ word: (text: String, tag: NLTag?)) -> Bool {
        guard let tag = word.tag else { return false }
        return [.punctuation, .sentenceTerminator, .openQuote, .closeQuote, .openParenthesis,
                .closeParenthesis, .otherPunctuation, .dash].contains(tag)
    }

    static func isSubject(_ word: (text: String, tag: NLTag?)) -> Bool {
        if subjectPronouns.contains(normalised(word.text)) { return true }
        return [.noun, .personalName, .organizationName, .placeName].contains(word.tag)
    }

    /// A noun naming one thing ("the boy", "Mary"), not several ("the boys").
    static func isSingularNoun(_ word: (text: String, tag: NLTag?)) -> Bool {
        guard [.noun, .personalName, .organizationName, .placeName].contains(word.tag) else { return false }
        if word.tag != .noun { return true }
        let w = normalised(word.text)
        return !(w.hasSuffix("s") && !w.hasSuffix("ss") && w.count > 2)
    }

    /// Whether a verb is past (true), present (false) or cannot say (nil).
    static func verbTense(_ word: (text: String, tag: NLTag?)) -> Bool? {
        let w = normalised(word.text)
        if irregularPast.contains(w) { return true }
        if presentWords.contains(w) { return false }
        guard word.tag == .verb else { return nil }
        if w.count > 4, w.hasSuffix("ed"), !w.hasSuffix("eed") { return true }
        if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss") { return false }
        return nil
    }

    /// The tense of the nearest verb before `index` in the sentence: by its
    /// own form ("sat"), else by what comes before it ("can take" is the
    /// present, "had taken" the past).
    static func tenseOfVerb(before index: Int, in words: [(text: String, tag: NLTag?)]) -> Bool? {
        var j = index - 1
        while j >= 0 {
            if words[j].tag == .sentenceTerminator { return nil }
            if words[j].tag == .verb, !sameSpelling.contains(normalised(words[j].text)) {
                if let tense = verbTense(words[j]) { return tense }
                guard let before = previousWord(before: j, in: words) else { return nil }
                let prev = normalised(words[before].text)
                if presentBefore.contains(prev) { return false }
                if perfectBefore.contains(prev) { return true }
                return nil
            }
            j -= 1
        }
        return nil
    }

    /// Whether the words around `index` are in the past (true), the present
    /// (false), or say nothing either way (nil). Within a quotation, only
    /// the quotation's own words count (dialogue in a past-tense book is
    /// often in the present).
    static func sentenceTense(around index: Int, in words: [(text: String, tag: NLTag?)]) -> Bool? {
        let isQuote: ((text: String, tag: NLTag?)) -> Bool = { w in
            w.tag == .openQuote || w.tag == .closeQuote || ["\"", "\u{201C}", "\u{201D}"].contains(w.text)
        }
        var from = 0, to = words.count
        if let open = words[..<index].lastIndex(where: isQuote) { from = open + 1 }
        if let close = words[(index + 1)...].firstIndex(where: isQuote) { to = close }
        var past = 0, present = 0
        for j in from..<to where j != index {
            let w = normalised(words[j].text)
            if pastTimeWords.contains(w) { past += 2; continue }
            if sameSpelling.contains(w) { continue }
            switch verbTense(words[j]) {
            case true?: past += 1
            case false?: present += 1
            case nil: break
            }
        }
        if past == present { return nil }
        return past > present
    }
}
