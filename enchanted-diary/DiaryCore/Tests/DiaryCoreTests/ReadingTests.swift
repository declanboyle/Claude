import XCTest
@testable import DiaryCore

final class ReadingTests: XCTestCase {
    let dictionary: Set = ["i", "have", "been", "thinking", "about", "you", "today", "hello", "tell", "me", "why", "again", "tomorrow", "and", "then", "it's"]
    func line(_ text: String, _ y: Double, x: Double = 0, confidence: Double = 0.9) -> RecognizedLine {
        RecognizedLine(text: text, confidence: confidence, x: x, y: y, width: Double(text.count) * 9, height: 20)
    }
    func judge(_ lines: [RecognizedLine]) -> Reading { ReadingJudge.judge(lines) { dictionary.contains($0) } }

    func testJoinsWrappedLinesInReadingOrder() {
        XCTAssertEqual(judge([line("about you today", 32), line("I have been thinking", 0)]),
                       Reading(text: "I have been thinking about you today", verdict: .clear))
    }
    func testFragmentsOfOneLineReadLeftToRight() {
        XCTAssertEqual(judge([line("thinking", 3, x: 200), line("I have been", 0)]).text, "I have been thinking")
    }
    func testKeepsParagraphs() {
        XCTAssertEqual(judge([line("hello", 0), line("tell me why", 30), line("and then", 60), line("tomorrow", 140), line("again", 170)]).text,
                       "hello tell me why and then\ntomorrow again")
    }
    func testRejoinsHyphenatedWords() {
        XCTAssertEqual(judge([line("I have been think-", 0), line("ing about you", 30)]).text, "I have been thinking about you")
    }
    func testDoubtsLowConfidenceAndNonsense() {
        XCTAssertEqual(judge([line("hello tell me", 0, confidence: 0.3)]).verdict, .doubtful)
        XCTAssertEqual(judge([line("hcllo tcll mc wby", 0, confidence: 1)]).verdict, .doubtful)
        XCTAssertEqual(judge([line("hello tcll me why", 0)]).verdict, .clear, "one odd word is no reason to interrupt")
    }
    func testNamesAreNotMistakes() {
        XCTAssertEqual(judge([line("tell me about Eleanor and Ptolemy", 0)]).verdict, .clear)
        XCTAssertEqual(judge([line("TELL ME WHY", 0)]).verdict, .clear)
        XCTAssertEqual(judge([line("TCLL MC WBY", 0)]).verdict, .doubtful)
        XCTAssertEqual(judge([line("it’s today", 0)]).verdict, .clear)
    }
    func testNothingAndPunctuation() {
        XCTAssertEqual(judge([]).verdict, .illegible)
        XCTAssertEqual(judge([line("?", 0)]), Reading(text: "?", verdict: .clear))
        XCTAssertEqual(judge([line("~.", 0)]).verdict, .doubtful)
    }
    func testDoubtsAReadingThatLeavesInkUnread() {
        let lines = [RecognizedLine(text: "am last week", confidence: 1, x: 0, y: 0, width: 100, height: 20)]
        let within = (0..<10).map { (x: Double($0) * 10, y: 10.0) }, beyond = (0..<10).map { (x: 200 + Double($0) * 10, y: 10.0) }
        XCTAssertEqual(ReadingJudge.inkRead(within, in: lines), 1)
        XCTAssertEqual(ReadingJudge.inkRead(within + beyond, in: lines), 0.5)
        XCTAssertEqual(ReadingJudge.judge(lines, inkRead: 1) { _ in true }.verdict, .clear)
        XCTAssertEqual(ReadingJudge.judge(lines, inkRead: 0.5) { _ in true }.verdict, .doubtful)
    }
    func testDoubtsTooFewLettersForTheSpace() {
        func verdict(_ text: String, width: Double) -> Reading.Verdict {
            ReadingJudge.judge([RecognizedLine(text: text, confidence: 1, x: 0, y: 0, width: width, height: 50)]) { _ in true }.verdict
        }
        XCTAssertEqual(verdict("star ten among about our", width: 480), .clear)
        XCTAssertEqual(verdict("star ten among about our", width: 1000), .doubtful)
        XCTAssertEqual(verdict("TELL ME WHY", width: 550), .clear)
        XCTAssertEqual(verdict("Hi", width: 90), .clear)
    }
    func testASecondLookSettlesOrDoubts() {
        func settle(_ first: String, _ second: String) -> Reading {
            ReadingJudge.judge([line(first, 0)], again: [line(second, 0)]) { ["tell", "me", "why", "some", "ass", "last", "week"].contains($0) }
        }
        XCTAssertEqual(settle("Tell me why", "tell me why?"), Reading(text: "Tell me why", verdict: .clear))
        XCTAssertEqual(settle("lell me why", "Tell me why"), Reading(text: "Tell me why", verdict: .clear))
        XCTAssertEqual(settle("Tell me why", "lell me why"), Reading(text: "Tell me why", verdict: .clear))
        XCTAssertEqual(settle("Tell me why some ass", "Tell me last week").verdict, .doubtful)
        XCTAssertEqual(settle("Tell me why", "").verdict, .doubtful)
        XCTAssertEqual(settle("?", "?").verdict, .clear)
    }
    func testJoiningPages() {
        let clear = Reading(text: "a", verdict: .clear), none = Reading(text: "", verdict: .illegible)
        XCTAssertEqual(Reading.joining([clear, clear]), Reading(text: "a\na", verdict: .clear))
        XCTAssertEqual(Reading.joining([clear, none]).verdict, .doubtful)
        XCTAssertEqual(Reading.joining([none]).verdict, .illegible)
    }

    func testLedgerSurvivesStorageAndClockChanges() {
        var ledger = StrokeLedger()
        let first = Date(timeIntervalSinceReferenceDate: 800_000_000.1234567), earlier = first.addingTimeInterval(-3600)
        ledger.settle(first)
        let restored = StrokeLedger(data: ledger.data)
        XCTAssertTrue(restored.isSettled(first))
        XCTAssertTrue(restored.isSettled(first.addingTimeInterval(0.0004)))
        XCTAssertFalse(restored.isSettled(earlier), "writing made after the clock moved back is still new")
        XCTAssertFalse(restored.isSettled(first.addingTimeInterval(0.05)))
        XCTAssertEqual(StrokeLedger(data: nil), StrokeLedger())
    }
}
