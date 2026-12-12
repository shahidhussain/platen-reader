import AVFoundation
import os

/// Read aloud with Apple's voices (AVSpeechSynthesizer): every language, and
/// English for readers who have not downloaded the natural voice. The voice
/// is the best installed one for the book's language (`AppleVoices.best`),
/// or the one chosen in Settings.
@MainActor
final class AppleSpeechEngine: NSObject, SpeechEngine {
    var onStart: ((Int) -> Void)?
    var onFinish: ((Int) -> Void)?
    var onWord: ((Int, NSRange) -> Void)?
    var speed: Double = 1

    /// A voice the reader chose in Settings, used where it speaks the book's
    /// language.
    var preferredVoice: String?

    private let synthesizer = AVSpeechSynthesizer()
    private var ids: [ObjectIdentifier: Int] = [:]

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Apple's installed voices, as `AppleVoices` takes them. Asking iOS for
    /// them takes seconds on a phone with many voices (seen as 2 to 3 s
    /// stalls of the main thread, 22 Nov 2026), so the list is kept: read in
    /// the background at launch (`prepareVoices`), and again whenever iOS
    /// says the installed voices changed.
    nonisolated static func installedVoices() -> [AppleVoiceInfo] {
        voiceCache.withLock { cached in
            if let cached { return cached }
            let voices = readVoices()
            cached = voices
            return voices
        }
    }

    /// Reads the voice list on a background queue, so the first book read
    /// aloud does not wait for it, and keeps it current.
    nonisolated static func prepareVoices() {
        DispatchQueue.global(qos: .utility).async { _ = installedVoices() }
        NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
                                               object: nil, queue: nil) { _ in
            voiceCache.withLock { $0 = nil }
            DispatchQueue.global(qos: .utility).async { _ = installedVoices() }
        }
    }

    nonisolated private static let voiceCache = OSAllocatedUnfairLock<[AppleVoiceInfo]?>(initialState: nil)

    nonisolated private static func readVoices() -> [AppleVoiceInfo] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            let quality: AppleVoiceInfo.Quality
            switch voice.quality {
            case .premium: quality = .premium
            case .enhanced: quality = .enhanced
            default: quality = .standard
            }
            return AppleVoiceInfo(identifier: voice.identifier, name: voice.name,
                                  language: voice.language, quality: quality)
        }
    }

    /// The voice to use for `language`.
    func voice(for language: String) -> AVSpeechSynthesisVoice? {
        if let info = AppleVoices.best(for: language, among: Self.installedVoices(), preferred: preferredVoice),
           let voice = AVSpeechSynthesisVoice(identifier: info.identifier) {
            return voice
        }
        return AVSpeechSynthesisVoice(language: language)
    }

    /// Apple's rate for a speed (1 is normal, 2 twice as fast).
    ///
    /// Apple's scale runs from 0 to 1 with 0.5 as the normal pace, and it is
    /// not a simple multiple. Timed with Apple's own voices on a Mac and in
    /// the iOS Simulator (12 Dec 2026, the same on both): above normal, each
    /// 0.1 of rate adds 0.6 to the speed (0.75 is two and a half times, 1 is
    /// four times); below it, each 0.1 takes off 0.1 (0 is half speed). The
    /// rate used to be half the speed, so "1.5×" really spoke at 2.5 times,
    /// "1.25×" at 1.75, and "0.75×" at about 0.9; now each speed is what it
    /// says, as the natural voice's always were.
    nonisolated static func rate(forSpeed speed: Double) -> Float {
        let normal = Double(AVSpeechUtteranceDefaultSpeechRate)
        let rate = speed >= 1 ? normal + (speed - 1) / 6 : normal - (1 - speed)
        return Float(min(max(rate, Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate)))
    }

    func enqueue(_ sentences: [(id: Int, text: String)], language: String) {
        let voice = voice(for: language)
        let rate = Self.rate(forSpeed: speed)
        for sentence in sentences {
            let utterance = AVSpeechUtterance(string: sentence.text)
            utterance.voice = voice
            utterance.rate = rate
            utterance.prefersAssistiveTechnologySettings = false
            ids[ObjectIdentifier(utterance)] = sentence.id
            synthesizer.speak(utterance)
        }
    }

    func pause() { synthesizer.pauseSpeaking(at: .word) }
    func resume() { synthesizer.continueSpeaking() }

    func stop() {
        ids.removeAll()
        synthesizer.stopSpeaking(at: .immediate)
    }
}

extension AppleSpeechEngine: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in
            if let id = self.ids[key] { self.onStart?(id) }
        }
    }

    /// Each word as it is about to be spoken, for the page's underline.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in
            if let id = self.ids[key] { self.onWord?(id, characterRange) }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in
            if let id = self.ids.removeValue(forKey: key) { self.onFinish?(id) }
        }
    }
}
