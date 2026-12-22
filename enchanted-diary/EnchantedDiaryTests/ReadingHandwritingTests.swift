import PencilKit
import XCTest
@testable import DiaryCore
@testable import EnchantedDiary

/// Runs Apple's Vision for real, on handwriting made of pen strokes.
@MainActor
final class ReadingHandwritingTests: XCTestCase {
    private func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter }.map(String.init))
    }

    func testReadsNeatHandwriting() async throws {
        for text in ["What makes a good life?", "I have been thinking about our conversation from last week, and I am not sure you were right."] {
            let reading = try await HandwritingReader.read(Penmanship.write(text))
            print("VISION neat:", reading)
            XCTAssertEqual(reading.verdict, .clear)
            XCTAssertGreaterThanOrEqual(Double(words(reading.text).intersection(words(text)).count) / Double(words(text).count), 0.85, reading.text)
        }
    }

    /// Cursive is harder. What matters is that a poor reading is never passed off as a good one.
    func testIsHonestAboutCursive() async throws {
        let text = "I have been thinking about our conversation from last week"
        for hand in [PenHand.ID.correspondent, .copperplate, .chancery] {
            for size in [40.0, 64] {
                let reading = try await HandwritingReader.read(Penmanship.write(text, hand: hand, size: size))
                let share = Double(words(reading.text).intersection(words(text)).count) / Double(words(text).count)
                print("VISION \(hand) \(size):", share, reading)
                if reading.verdict == .clear { XCTAssertGreaterThanOrEqual(share, 0.7, "trusted a bad reading: \(reading.text)") }
            }
        }
    }

    func testScribblesAreNotWords() async throws {
        let scribble = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: (0..<80).map {
            let t = Double($0) / 6
            return PKStrokePoint(location: CGPoint(x: 200 + t * 12 + 60 * sin(t * 2.3), y: 300 + 50 * cos(t * 3.1)), timeOffset: t,
                                 size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }, creationDate: .now))
        let reading = try await HandwritingReader.read(PKDrawing(strokes: [scribble]))
        print("VISION scribble:", reading)
        XCTAssertNotEqual(reading.verdict, .clear)
        let nothing = try await HandwritingReader.read(PKDrawing())
        XCTAssertEqual(nothing.verdict, .illegible)
    }
}
