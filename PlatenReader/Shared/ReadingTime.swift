import Foundation

/// A rough time to read some text, for "12 min left in chapter" in the
/// location line (Settings: Show Time Left in Chapter). An estimate, said
/// as one: it goes by the text's length and a usual reading pace, not by
/// measuring the reader, so nothing about how anyone reads is kept.
enum ReadingTime {
    /// Characters a minute, counting the spaces between words.
    ///
    /// - Reading to oneself: about 240 words a minute for English prose, at
    ///   six characters a word with its space. Chinese, Japanese and Korean
    ///   are written without spaces, a character carrying more: about 400.
    /// - Read aloud (`aloudAt`: the speed chosen): the voices speak about
    ///   165 words a minute at 1×, or about 280 characters in those
    ///   languages.
    static func charactersPerMinute(language: String?, aloudAt speed: Double? = nil) -> Double {
        let code = (language ?? "").lowercased()
        let dense = ["zh", "ja", "ko"].contains { code.hasPrefix($0) }
        if let speed { return (dense ? 280 : 990) * max(speed, 0.1) }
        return dense ? 400 : 1440
    }

    /// Whole minutes to read `characters`, at least one.
    static func minutes(characters: Int, language: String?, aloudAt speed: Double? = nil) -> Int {
        max(1, Int((Double(max(characters, 0)) / charactersPerMinute(language: language, aloudAt: speed)).rounded()))
    }

    /// The time as the location line says it: "12 min", "1 hr, 5 min".
    static func text(minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
