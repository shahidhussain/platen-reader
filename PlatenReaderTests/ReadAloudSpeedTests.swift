import AVFoundation
import XCTest
@testable import PlatenReader

/// Read aloud's speeds, up to three times normal (GitHub issue 85): each
/// voice reaches them its own way.
final class ReadAloudSpeedTests: XCTestCase {
    /// The list goes from slower than normal to three times, in order, and
    /// keeps every speed readers already had.
    func testTheSpeedsOffered() {
        let speeds = ReadAloudSettings.speeds
        XCTAssertEqual(speeds, speeds.sorted())
        XCTAssertEqual(speeds.last, 3)
        for old in [0.75, 0.9, 1, 1.1, 1.25, 1.5] { XCTAssertTrue(speeds.contains(old)) }
        XCTAssertEqual(ReadAloudSettings.speedText(2.5), "2.5×")
        XCTAssertEqual(ReadAloudSettings.speedText(3), "3×")
    }

    /// Apple's rate for each speed, by the scale measured from its voices:
    /// 0.5 is normal, 0.75 two and a half times, 1 (the most) four times;
    /// below normal, 0.25 is three quarters.
    func testApplesRateForASpeed() {
        XCTAssertEqual(AppleSpeechEngine.rate(forSpeed: 1), AVSpeechUtteranceDefaultSpeechRate, accuracy: 0.001)
        XCTAssertEqual(AppleSpeechEngine.rate(forSpeed: 2.5), 0.75, accuracy: 0.001)
        XCTAssertEqual(AppleSpeechEngine.rate(forSpeed: 3), 0.5 + 2.0 / 6, accuracy: 0.001)
        XCTAssertEqual(AppleSpeechEngine.rate(forSpeed: 0.75), 0.25, accuracy: 0.001)
        // Every speed offered is within Apple's range, and faster is faster.
        let rates = ReadAloudSettings.speeds.map(AppleSpeechEngine.rate(forSpeed:))
        XCTAssertEqual(rates, rates.sorted())
        XCTAssertTrue(rates.allSatisfy { $0 > AVSpeechUtteranceMinimumSpeechRate && $0 < AVSpeechUtteranceMaximumSpeechRate })
        // Past the end of the scale it stops at the ends.
        XCTAssertEqual(AppleSpeechEngine.rate(forSpeed: 10), AVSpeechUtteranceMaximumSpeechRate)
        XCTAssertEqual(AppleSpeechEngine.rate(forSpeed: 0.1), AVSpeechUtteranceMinimumSpeechRate)
    }

    /// The natural voice: the model speaks up to one and a half times
    /// itself, and its sound is played faster for the rest.
    func testTheNaturalVoicesSpeedInTwoParts() {
        for speed in [0.75, 1, 1.5] {
            let parts = KokoroSpeechEngine.parts(ofSpeed: speed)
            XCTAssertEqual(parts.model, speed)
            XCTAssertEqual(parts.stretch, 1, "the model alone, as it always was")
        }
        let fast = KokoroSpeechEngine.parts(ofSpeed: 3)
        XCTAssertEqual(fast.model, 1.5)
        XCTAssertEqual(fast.stretch, 2, accuracy: 0.0001)
        for speed in ReadAloudSettings.speeds {
            let parts = KokoroSpeechEngine.parts(ofSpeed: speed)
            XCTAssertEqual(parts.model * parts.stretch, speed, accuracy: 0.0001)
        }
    }
}
