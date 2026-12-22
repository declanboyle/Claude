import XCTest
@testable import DiaryCore

final class RecallTests: XCTestCase {
    var calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/London")!; c.firstWeekday = 2; return c }()
    /// A Tuesday.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 21))! }
    var recall: Recall { Recall(calendar: calendar) }

    func past(_ writer: String, daysAgo: Double, diary: String = "") -> PastExchange {
        PastExchange(id: UUID(), conversation: UUID(), date: now.addingTimeInterval(-daysAgo * 86_400), writer: writer, diary: diary)
    }
    func recalled(_ entry: String, _ past: [PastExchange]) -> [String] { recall.passages(for: entry, from: past, now: now).map(\.writer) }

    func testFindsTheSameSubjectInOtherWords() {
        let pages = [past("I painted the boat with Ana", daysAgo: 90), past("Work was slow", daysAgo: 60), past("Rain all afternoon", daysAgo: 40)]
        XCTAssertEqual(recalled("I want to go back to painting", pages), ["I painted the boat with Ana"])
    }
    func testLastWeek() {
        let pages = [past("We argued over Kant", daysAgo: 8), past("Bought a kettle", daysAgo: 30), past("Slept badly", daysAgo: 45)]
        XCTAssertEqual(recalled("I've been thinking about our conversation from last week.", pages), ["We argued over Kant"])
    }
    func testOtherTimes() {
        let pages = [past("alpha", daysAgo: 1), past("bravo", daysAgo: 21), past("charlie", daysAgo: 60)]
        XCTAssertTrue(recalled("What I wrote yesterday", pages).contains("alpha"))
        XCTAssertTrue(recalled("Remember three weeks ago?", pages).contains("bravo"))
        XCTAssertTrue(recalled("Remember 2 months ago?", pages).contains("charlie"))
        XCTAssertFalse(recalled("Remember three weeks ago?", pages).contains("charlie"))
    }
    func testWeekdays() {
        let windows = Recall.timeWindows(in: "What I said on Tuesday, and last Sunday.", now: now, calendar: calendar)
        XCTAssertEqual(windows.map { calendar.component(.day, from: $0.lowerBound) }.sorted(), [15, 20])
    }
    func testAlwaysCarriesTheLatestRecentPage() {
        XCTAssertEqual(recalled("Zebras.", [past("Bought a kettle", daysAgo: 3), past("Sold a chair", daysAgo: 5)]), ["Bought a kettle"])
        XCTAssertEqual(recalled("Zebras.", [past("Bought a kettle", daysAgo: 30)]), [], "but does not drag up something old and unrelated")
    }
    func testRespectsItsBudget() {
        let pages = (0..<40).map { past("kettle " + String(repeating: "word ", count: 400), daysAgo: Double($0)) }
        let kept = recall.passages(for: "the kettle", from: pages, now: now)
        XCTAssertLessThanOrEqual(kept.reduce(0) { $0 + $1.writer.count }, 6_100)
        XCTAssertFalse(kept.isEmpty)
        XCTAssertEqual(kept.map(\.date), kept.map(\.date).sorted())
    }
    func testNothingFromNothing() { XCTAssertEqual(recalled("kettle", []), []) }
    func testFastOverYearsOfWriting() {
        let pages = (0..<3000).map { past("Entry \($0) about the garden and the long wet evening we spent there", daysAgo: Double($0) / 3, diary: "A garden is patience made visible.") }
        let start = Date()
        _ = recall.passages(for: "the garden last month", from: pages, now: now)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }
}
