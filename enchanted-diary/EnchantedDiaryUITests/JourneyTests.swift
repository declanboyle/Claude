import XCTest

/// Uses the app as a person would: writing real letters on the glass with a finger.
/// Needs `server/test/e2e-server.ts` running.
final class JourneyTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        try await provider("mode?name=normal")
        try await provider("reply?text=You%20ask%20as%20though%20the%20answer%20were%20hiding.%20Perhaps%20it%20is%20only%20waiting%20to%20be%20asked%20properly.")
        await MainActor.run {
            XCUIDevice.shared.orientation = .portrait
            app = XCUIApplication()
        }
    }

    override func tearDown() async throws {
        guard let run = testRun, !run.hasSucceeded else { return }
        await MainActor.run {
            picture("failure \(name.filter(\.isLetter))")
            for line in app.debugDescription.split(separator: "\n").prefix(120) { print("TREE|\(line)") }
        }
    }

    private func provider(_ command: String) async throws {
        _ = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8788/\(command)")!)
    }

    @MainActor private func launch(_ arguments: [String]) {
        app.launchArguments = arguments
        app.launch()
    }

    @MainActor private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static let letters: [Character: [[(Double, Double)]]] = [
        "T": [[(0, 0), (1, 0)], [(0.5, 0), (0.5, 1)]],
        "E": [[(0, 0), (0, 1)], [(0, 0), (0.8, 0)], [(0, 0.5), (0.7, 0.5)], [(0, 1), (0.8, 1)]],
        "L": [[(0, 0), (0, 1)], [(0, 1), (0.8, 1)]],
        "M": [[(0, 1), (0, 0)], [(0, 0), (0.5, 0.7)], [(0.5, 0.7), (1, 0)], [(1, 0), (1, 1)]],
        "W": [[(0, 0), (0.25, 1)], [(0.25, 1), (0.5, 0.3)], [(0.5, 0.3), (0.75, 1)], [(0.75, 1), (1, 0)]],
        "H": [[(0, 0), (0, 1)], [(1, 0), (1, 1)], [(0, 0.5), (1, 0.5)]],
        "Y": [[(0, 0), (0.5, 0.5)], [(1, 0), (0.5, 0.5)], [(0.5, 0.5), (0.5, 1)]],
    ]

    @MainActor private func write(_ text: String, x: Double = 90, y: Double, height: Double = 56) {
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        var left = x
        for character in text {
            defer { left += character == " " ? height * 0.6 : height * 0.95 }
            for line in Self.letters[character] ?? [] {
                func point(_ p: (Double, Double)) -> XCUICoordinate {
                    origin.withOffset(CGVector(dx: left + p.0 * height * 0.62, dy: y + p.1 * height))
                }
                point(line[0]).press(forDuration: 0.02, thenDragTo: point(line[1]), withVelocity: 600, thenHoldForDuration: 0)
            }
        }
    }

    @MainActor private var ask: XCUIElement { app.buttons["Ask the diary"].firstMatch }
    @MainActor private var replies: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "diary-reply") }

    @MainActor private func tapWhenReady(_ element: XCUIElement, timeout: Double = 10) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(element)")
        let ready = expectation(for: NSPredicate(format: "isHittable == true && isEnabled == true"), evaluatedWith: element)
        wait(for: [ready], timeout: timeout)
        element.tap()
    }

    @MainActor private func waitForReply(ending: String, count: Int = 1) {
        let predicate = NSPredicate { _, _ in
            let all = self.replies.allElementsBoundByIndex
            return all.count >= count && all.last!.label.hasSuffix(ending)
        }
        wait(for: [expectation(for: predicate, evaluatedWith: nil)], timeout: 40)
    }

    @MainActor func testTheWholeJourney() async throws {
        launch(["-test-reset"])

        // First run: read the introduction and connect, through the interface.
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(3))
        picture("01-introduction")
        for _ in 0..<3 { app.buttons["Continue"].tap() }
        app.buttons["Connect the diary"].tap()
        let address = app.textFields["server-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap(); address.typeText("127.0.0.1:8787")
        let token = app.secureTextFields["server-token"]
        token.tap(); token.typeText("ui-test-token-ui-test-token")
        app.buttons["Connect"].tap()
        tapWhenReady(app.buttons["Begin writing"])

        // A blank page, then words.
        XCTAssertTrue(app.buttons["Library"].waitForExistence(timeout: 5))
        picture("02-blank-page")
        XCTAssertFalse(ask.exists, "there is nothing to ask yet")
        write("TELL ME WHY", y: 150)
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        picture("03-written")
        tapWhenReady(ask)
        XCTAssertTrue(replies.firstMatch.waitForExistence(timeout: 30))
        try await Task.sleep(for: .seconds(1))
        picture("04-writing-back")
        waitForReply(ending: "properly.")
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(6))
        picture("05-answered")

        // What was read from the finger's strokes, by Vision, for real.
        app.buttons["More"].tap()
        app.buttons["What the diary read"].tap()
        XCTAssertTrue(app.staticTexts["TELL ME WHY"].waitForExistence(timeout: 5), app.debugDescription)
        picture("06-transcript")
        app.buttons["Close"].tap()

        // Carry on beneath the reply.
        write("WHY ME", y: replies.firstMatch.frame.maxY + 40)
        tapWhenReady(ask)
        waitForReply(ending: "properly.", count: 2)
        try await Task.sleep(for: .seconds(7))
        picture("07-second-exchange")

        // Everything is still there after the app is killed.
        app.terminate()
        launch([])
        waitForReply(ending: "properly.", count: 2)
        picture("08-after-restart")

        XCUIDevice.shared.orientation = .landscapeLeft
        try await Task.sleep(for: .seconds(2))
        picture("09-landscape")
        XCTAssertTrue(app.buttons["Library"].isHittable)
        XCUIDevice.shared.orientation = .portrait
        try await Task.sleep(for: .seconds(1))

        // The library.
        app.buttons["Library"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["conversation"].firstMatch.waitForExistence(timeout: 5))
        picture("10-library")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("hiding")
        let result = app.buttons.containing(NSPredicate(format: "label CONTAINS 'hiding'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()
        waitForReply(ending: "properly.", count: 2)

        // Settings, and the memory the diary asked to keep.
        app.buttons["More"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        picture("11-settings")
        for _ in 0..<6 where !app.buttons["What the diary remembers"].isHittable { app.swipeUp() }
        app.buttons["What the diary remembers"].tap()
        tapWhenReady(app.buttons["Yes"].firstMatch)
        XCTAssertTrue(app.staticTexts["You are testing an old book."].waitForExistence(timeout: 5))
        picture("12-memory")
    }

    @MainActor func testPenToolsAndPages() async throws {
        launch(["-test-reset", "-test-connected"])
        XCTAssertTrue(app.buttons["Library"].waitForExistence(timeout: 20))
        let undo = app.buttons["Undo"], redo = app.buttons["Redo"]
        XCTAssertFalse(undo.isEnabled)
        write("L", y: 200, height: 120)
        tapWhenReady(undo); tapWhenReady(undo)
        XCTAssertTrue(ask.waitForNonExistence(timeout: 5), "undo removed every stroke")
        tapWhenReady(redo)
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "redo brought one back")
        tapWhenReady(redo)

        // Rub it all out.
        app.buttons["Eraser"].tap()
        XCTAssertTrue(app.buttons["Eraser"].isSelected)
        write("L", y: 200, height: 120)
        write("L", x: 86, y: 196, height: 128)
        write("L", x: 94, y: 204, height: 116)
        picture("20-erased")
        app.buttons["Eraser"].tap()

        write("H", y: 400)
        tapWhenReady(app.buttons["New page"])
        XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 5))
        tapWhenReady(app.buttons["Previous page"])
        XCTAssertTrue(app.staticTexts["Page 1 of 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Next page"].isEnabled)
        XCTAssertTrue(ask.exists, "unsent writing is still waiting")

        app.buttons["New conversation"].tap()
        XCTAssertTrue(ask.waitForNonExistence(timeout: 5))
        app.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["Not yet shown to the diary"].waitForExistence(timeout: 5))
    }

    @MainActor func testTroubleIsSaidQuietlyAndLosesNothing() async throws {
        launch(["-test-reset", "-test-connected"])
        XCTAssertTrue(app.buttons["Library"].waitForExistence(timeout: 20))
        try await provider("mode?name=cut")
        write("TELL ME WHY", y: 150)
        tapWhenReady(ask)
        XCTAssertTrue(app.staticTexts["notice"].waitForExistence(timeout: 30))
        picture("30-interrupted")
        try await provider("mode?name=normal")
        app.buttons["Ask again"].tap()
        waitForReply(ending: "properly.")
    }
}
