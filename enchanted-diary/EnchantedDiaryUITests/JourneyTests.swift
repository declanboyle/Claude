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
        guard let run = testRun, run.totalFailureCount > 0 else { return }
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

    private struct Stopped: Error {}

    /// Ends the test when something is wrong. An async test otherwise runs on after a failure, into the next one.
    @MainActor private func check(_ condition: Bool, _ message: String = "", line: UInt = #line) throws {
        guard !condition else { return }
        XCTFail(message, line: line)
        throw Stopped()
    }

    @MainActor private func wait(_ what: String, timeout: Double, line: UInt = #line, until condition: () -> Bool) async throws {
        let end = Date.now.addingTimeInterval(timeout)
        while !condition() {
            try check(Date.now < end, "timed out waiting for \(what)", line: line)
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Touches the middle of `element`, as a finger would. With `until`, checks that it had its effect, and touches again if not.
    /// XCUITest's `isHittable` is not consulted: it is wrong about menus, and raises errors about controls that are fading in.
    @MainActor private func tapWhenReady(_ element: XCUIElement, line: UInt = #line, until done: (() -> Bool)? = nil) async throws {
        try await wait("\(element)", timeout: 15, line: line) { element.exists && element.isEnabled }
        // Controls return, and accept touches, about a second after the pen lifts.
        try await Task.sleep(for: .milliseconds(1400))
        for attempt in 1...3 {
            if attempt > 1 { print("TAP retried, line \(line)") }
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            guard let done else { return }
            let end = Date.now.addingTimeInterval(6)
            while Date.now < end {
                if done() { return }
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        try check(false, "touching \(element) did nothing", line: line)
    }

    @MainActor private func waitForReply(ending: String, count: Int = 1, line: UInt = #line) async throws {
        try await wait("\(count) replies ending \(ending)", timeout: 90, line: line) {
            let all = replies.allElementsBoundByIndex
            return all.count >= count && all.last!.label.hasSuffix(ending)
        }
    }

    @MainActor func testTheWholeJourney() async throws {
        launch(["-test-reset"])

        // First run: read the introduction and connect, through the interface.
        try check(app.buttons["Skip"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(3))
        picture("01-introduction")
        for step in 1...3 {
            try check(app.staticTexts["\(step) of 4"].waitForExistence(timeout: 5))
            try await tapWhenReady(app.buttons["Continue"]) { self.app.staticTexts["\(step + 1) of 4"].exists }
        }
        try await tapWhenReady(app.buttons["Connect the diary"]) { self.app.textFields["server-address"].exists }
        let address = app.textFields["server-address"]
        try check(address.waitForExistence(timeout: 5))
        address.tap(); address.typeText("127.0.0.1:8787")
        let token = app.secureTextFields["server-token"]
        token.tap(); token.typeText("ui-test-token-ui-test-token")
        try await tapWhenReady(app.buttons["Connect"])
        try await tapWhenReady(app.buttons["Begin writing"]) { self.app.buttons["Library"].exists }

        // A blank page, then words.
        try check(app.buttons["Library"].waitForExistence(timeout: 5))
        picture("02-blank-page")
        try check(!ask.exists, "there is nothing to ask yet")
        write("TELL ME WHY", y: 150)
        try check(ask.waitForExistence(timeout: 5))
        picture("03-written")
        try await tapWhenReady(ask) { !self.ask.exists }
        try check(replies.firstMatch.waitForExistence(timeout: 90))
        try await Task.sleep(for: .seconds(1))
        picture("04-writing-back")
        try await waitForReply(ending: "properly.")
        try check(app.buttons["Undo"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(6))
        picture("05-answered")

        // What was read from the finger's strokes, by Vision, for real.
        try await tapWhenReady(app.buttons["More"]) { self.app.buttons["What the diary read"].exists }
        try await tapWhenReady(app.buttons["What the diary read"])
        try check(app.staticTexts["TELL ME WHY"].waitForExistence(timeout: 5), app.debugDescription)
        picture("06-transcript")
        try await tapWhenReady(app.buttons["Close"]) { !self.app.buttons["Close"].exists }

        // Carry on beneath the reply.
        write("WHY ME", y: replies.firstMatch.frame.maxY + 40)
        try await tapWhenReady(ask) { !self.ask.exists }
        try await waitForReply(ending: "properly.", count: 2)
        try await Task.sleep(for: .seconds(7))
        picture("07-second-exchange")

        // Everything is still there after the app is killed.
        app.terminate()
        launch([])
        try await waitForReply(ending: "properly.", count: 2)
        picture("08-after-restart")

        XCUIDevice.shared.orientation = .landscapeLeft
        try await Task.sleep(for: .seconds(2))
        picture("09-landscape")
        try check(app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height, "the app turns with the iPad")
        try check(app.windows.firstMatch.frame.contains(app.buttons["Library"].frame), "the controls stay on screen when turned")
        XCUIDevice.shared.orientation = .portrait
        try await Task.sleep(for: .seconds(1))

        // The library.
        try await tapWhenReady(app.buttons["Library"])
        try check(app.descendants(matching: .any)["conversation"].firstMatch.waitForExistence(timeout: 5))
        picture("10-library")
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("hiding")
        let result = app.buttons.containing(NSPredicate(format: "label CONTAINS 'hiding'")).firstMatch
        try check(result.waitForExistence(timeout: 5))
        result.tap()
        try await waitForReply(ending: "properly.", count: 2)

        // Settings, and the memory the diary asked to keep.
        try await tapWhenReady(app.buttons["More"]) { self.app.buttons["Settings"].exists }
        try await tapWhenReady(app.buttons["Settings"])
        try check(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        picture("11-settings")
        let remembers = app.buttons["What the diary remembers"]
        for _ in 0..<6 where !remembers.exists || remembers.frame.maxY > app.windows.firstMatch.frame.maxY - 80 { app.swipeUp() }
        try await tapWhenReady(app.buttons["What the diary remembers"])
        try await tapWhenReady(app.buttons["Yes"].firstMatch)
        try check(app.staticTexts["You are testing an old book."].waitForExistence(timeout: 5))
        picture("12-memory")
    }

    @MainActor func testPenToolsAndPages() async throws {
        launch(["-test-reset", "-test-connected"])
        try check(app.buttons["Library"].waitForExistence(timeout: 20))
        let undo = app.buttons["Undo"], redo = app.buttons["Redo"]
        try check(!undo.isEnabled)
        write("L", y: 200, height: 120)
        try await tapWhenReady(undo); try await tapWhenReady(undo)
        try check(ask.waitForNonExistence(timeout: 5), "undo removed every stroke")
        try await tapWhenReady(redo)
        try check(ask.waitForExistence(timeout: 5), "redo brought one back")
        try await tapWhenReady(redo)

        // Rub it all out.
        try await tapWhenReady(app.buttons["Eraser"])
        try check(app.buttons["Eraser"].isSelected)
        write("L", y: 200, height: 120)
        write("L", x: 86, y: 196, height: 128)
        write("L", x: 94, y: 204, height: 116)
        picture("20-erased")
        try await tapWhenReady(app.buttons["Eraser"])

        write("H", y: 400)
        try await tapWhenReady(app.buttons["New page"])
        try check(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 5))
        try await tapWhenReady(app.buttons["Previous page"])
        try check(app.staticTexts["Page 1 of 2"].waitForExistence(timeout: 5))
        try check(app.buttons["Next page"].isEnabled)
        try check(ask.exists, "unsent writing is still waiting")

        try await tapWhenReady(app.buttons["New conversation"])
        try check(ask.waitForNonExistence(timeout: 5))
        try await tapWhenReady(app.buttons["Library"])
        try check(app.staticTexts["Not yet shown to the diary"].waitForExistence(timeout: 5))
    }

    @MainActor func testTroubleIsSaidQuietlyAndLosesNothing() async throws {
        launch(["-test-reset", "-test-connected"])
        try check(app.buttons["Library"].waitForExistence(timeout: 20))
        try await provider("mode?name=cut")
        write("TELL ME WHY", y: 150)
        try await tapWhenReady(ask) { !self.ask.exists }
        try check(app.staticTexts["notice"].waitForExistence(timeout: 90))
        picture("30-interrupted")
        try await provider("mode?name=normal")
        try await tapWhenReady(app.buttons["Ask again"]) { !self.app.buttons["Ask again"].exists }
        try await waitForReply(ending: "properly.")
    }
}
