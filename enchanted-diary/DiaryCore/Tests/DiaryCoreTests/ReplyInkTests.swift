import XCTest
@testable import DiaryCore

final class ReplyInkTests: XCTestCase {
    let first = WritingArea(left: 70, right: 764, top: 500, bottom: 1060)
    let following = WritingArea(left: 70, right: 764, top: 70, bottom: 1060)
    let sample = """
    You say you are tired of being careful, but every line here is careful. What would you write if nobody, not even you, were going to read it back?
    I ask because the last time you were careless you were also, briefly, happy.
    """
    func ink(_ hand: PenHand.ID = .correspondent, seed: UInt64 = 7) -> ReplyInk { ReplyInk(hand: .named(hand), seed: seed) }

    func testEveryHandWritesTheAlphabet() {
        for id in PenHand.ID.allCases {
            let hand = PenHand.named(id)
            for scalar in UnicodeScalar("!").value...UnicodeScalar("~").value {
                let character = Character(UnicodeScalar(scalar)!)
                XCTAssertFalse(hand.glyphs[character]?.strokes.isEmpty ?? true, "\(id) cannot write \(character)")
            }
            for character in "éèêëàâäçñöüùûôîïß“”‘’—–…£€" { XCTAssertTrue(hand.canWrite(character), "\(id) \(character)") }
        }
    }

    func testStaysInsideMarginsAndDescendsThePage() {
        for id in PenHand.ID.allCases {
            let ink = ink(id)
            let layout = ink.layout(sample, first: first, following: following)
            XCTAssertGreaterThan(layout.lines.count, 2)
            for line in layout.lines {
                XCTAssertGreaterThan(line.minX, first.left - ink.size * 0.6, "\(id): \(line.text)")
                XCTAssertLessThan(line.maxX, first.right + ink.size * 0.6, "\(id): \(line.text)")
                XCTAssertGreaterThan(line.minY, first.top - ink.size * 0.25, "\(id) must not touch the writing above")
                XCTAssertLessThan(line.maxY, first.bottom + ink.size * 0.25)
            }
            for (a, b) in zip(layout.lines, layout.lines.dropFirst()) { XCTAssertGreaterThan(b.baseline, a.baseline) }
        }
    }

    func testWritesEveryWordInOrder() {
        let layout = ink().layout(sample, first: first, following: following)
        XCTAssertEqual(layout.lines.map(\.text).joined(separator: " "),
                       sample.split(whereSeparator: \.isWhitespace).joined(separator: " "))
    }

    func testSameSeedSameInkDifferentSeedDifferentInk() {
        let a = ink().layout(sample, first: first, following: following)
        XCTAssertEqual(a, ink().layout(sample, first: first, following: following))
        XCTAssertNotEqual(a, ink(seed: 8).layout(sample, first: first, following: following))
    }

    func testRepeatedLettersAreNeverIdentical() {
        let line = ink().layout("eeee", first: first, following: following).lines[0]
        let shapes = line.strokes.map { stroke in stroke.points.map { [$0.x - stroke.points[0].x, $0.y - stroke.points[0].y] } }
        XCTAssertEqual(shapes.count, 4)
        for i in 0..<shapes.count { for j in 0..<i { XCTAssertNotEqual(shapes[i], shapes[j]) } }
    }

    /// The property that lets the pen begin before the reply has finished arriving.
    func testMoreTextNeverMovesInkAlreadyWritten() {
        let whole = ink().layout(sample, first: first, following: following).lines.flatMap(\.strokes)
        var arrived = ""
        for character in sample {
            arrived.append(character)
            let part = ink().layout(WritableText.settledPrefix(of: arrived), first: first, following: following).lines.flatMap(\.strokes)
            XCTAssertEqual(part[...], whole.prefix(part.count))
        }
    }

    func testThePenNeverGoesBackInTime() {
        let layout = ink().layout(sample, first: first, following: following)
        var last = -1.0
        for point in layout.lines.flatMap(\.strokes).flatMap(\.points) {
            XCTAssertGreaterThanOrEqual(point.time, last)
            XCTAssertGreaterThan(point.width, 0.3)
            XCTAssertLessThan(point.width, 4)
            last = point.time
        }
        XCTAssertGreaterThanOrEqual(layout.duration, last)
        let rate = Double(sample.count) / layout.duration
        print("PEN RATE", rate, "characters per second")
        XCTAssertGreaterThan(rate, 10); XCTAssertLessThan(rate, 40)
    }

    func testContinuesOntoFurtherPages() {
        let long = Array(repeating: sample, count: 14).joined(separator: "\n")
        let layout = ink().layout(long, first: first, following: following)
        XCTAssertGreaterThanOrEqual(layout.pageCount, 3)
        XCTAssertEqual(Set(layout.lines.map(\.page)).count, layout.pageCount, "no page is skipped")
        for line in layout.lines { XCTAssertLessThan(line.maxY, 1060 + 10) }
    }

    func testStartsOnTheNextPageWhenThereIsNoRoom() {
        let full = WritingArea(left: 70, right: 764, top: 1050, bottom: 1060)
        XCTAssertEqual(ink().layout("Yes.", first: full, following: following).lines.map(\.page), [1])
    }

    func testBreaksAWordTooLongForTheLine() {
        let layout = ink().layout(String(repeating: "abcdefghij", count: 12), first: first, following: following)
        XCTAssertGreaterThan(layout.lines.count, 1)
        for line in layout.lines { XCTAssertLessThan(line.maxX, first.right + 30) }
    }

    func testOnlyWritableCharactersReachThePen() {
        let hand = PenHand.named(.correspondent)
        XCTAssertEqual(WritableText.paragraphs("## A **bold** `claim` 🙂\n\n- œuvre", for: hand), [["A", "bold", "claim"], ["oeuvre"]])
        XCTAssertEqual(WritableText.paragraphs("Привет", for: hand).first?.first?.lowercased(), "privet")
        XCTAssertEqual(WritableText.paragraphs("- \n \n", for: hand), [["-"]])
        XCTAssertEqual(ink().layout("🙂", first: first, following: following).lines, [])
    }

    func testLayoutIsFastEnoughToRepeatWhileStreaming() {
        let long = Array(repeating: sample, count: 5).joined(separator: "\n")
        let ink = ink()
        measure { _ = ink.layout(long, first: first, following: following) }
    }
}
