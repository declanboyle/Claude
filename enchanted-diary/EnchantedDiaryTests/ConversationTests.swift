import PencilKit
import PDFKit
import XCTest
@testable import DiaryCore
@testable import EnchantedDiary

/// The whole journey, short of a finger on the glass: strokes, Vision, the real server
/// (with a stand-in for the AI provider), layout, storage. Needs `server/test/e2e-server.ts` running.
@MainActor
final class ConversationTests: XCTestCase {
    private var store: DiaryStore!
    private var preferences: Preferences!
    private var diary: DiaryController!
    private var canvas: PageCanvas!
    private var window: UIWindow!

    override func setUp() async throws {
        try await provider("mode?name=normal")
        try await provider("reply?text=You%20ask%20as%20though%20the%20answer%20were%20hiding.")
        store = try DiaryStore(inMemory: true)
        let defaults = UserDefaults(suiteName: "tests")!
        defaults.removePersistentDomain(forName: "tests")
        preferences = Preferences(defaults: defaults)
        try preferences.connect(Connection(address: "http://127.0.0.1:8787", token: "ui-test-token-ui-test-token")!)
        preferences.pace = .quick
        preferences.allowsReadingHelp = false
        begin()
    }

    private func begin() {
        diary = DiaryController(store: store, preferences: preferences)
        canvas = PageCanvas(frame: CGRect(x: 0, y: 0, width: 834, height: 1194))
        window = UIWindow(windowScene: UIApplication.shared.connectedScenes.first as! UIWindowScene)
        window.addSubview(canvas)
        window.isHidden = false
        diary.attach(canvas)
        canvas.layoutIfNeeded()
    }

    @discardableResult
    private func provider(_ command: String) async throws -> [String: Any] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8788/\(command)")!)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    private func write(_ text: String, at top: Double? = nil) {
        let below = canvas.ink.strokes.isEmpty ? 90 : canvas.ink.bounds.maxY + 30
        let new = Penmanship.write(text, at: top ?? below)
        diary.canvasInkDidChange(PKDrawing(strokes: canvas.ink.strokes + new.strokes))
        diary.flush()
        diary.turn(to: diary.pageIndex, animated: false)
    }

    private func wait(_ what: String, timeout: Double = 30, until condition: () -> Bool) async throws {
        let end = Date.now.addingTimeInterval(timeout)
        while !condition() {
            if Date.now > end { XCTFail("timed out: \(what), phase \(diary.phase), notice \(String(describing: diary.notice)), \(diary.penState)"); throw CancellationError() }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func askAndWait() async throws {
        XCTAssertTrue(diary.canAsk)
        diary.ask()
        try await wait("an answer") { diary.phase == .idle }
        if let doubt = diary.doubt { XCTFail("the writing was not read: \(doubt.reading)"); throw CancellationError() }
    }

    private func keepPicture(_ name: String) {
        canvas.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: canvas.bounds).image { _ in canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testWritingIsAnsweredBeneathItself() async throws {
        write("What makes a good life?")
        let before = canvas.ink
        try await askAndWait()
        let entry = try XCTUnwrap(diary.conversation.orderedEntries.first)
        XCTAssertEqual(entry.text, "What makes a good life?")
        XCTAssertEqual(entry.state, .answered)
        XCTAssertEqual(entry.replyText, "You ask as though the answer were hiding.")
        XCTAssertNil(diary.notice.flatMap { $0.action == .askAgain ? $0 : nil })

        XCTAssertEqual(canvas.ink, before, "the writer's ink is untouched")
        XCTAssertFalse(diary.hasUnsentInk)
        XCTAssertGreaterThan(entry.layout().lines[0].minY, before.bounds.maxY, "the reply does not overlap the writing")

        // Write back beneath the reply; only the new writing is read, and the model sees all of it.
        write("Tell me why", at: entry.layout().bottom(onPage: 0)! + 30)
        XCTAssertTrue(diary.hasUnsentInk)
        try await askAndWait()
        let second = try XCTUnwrap(diary.conversation.orderedEntries.last)
        XCTAssertEqual(second.text, "Tell me why")
        XCTAssertGreaterThan(second.layout().lines[0].minY, canvas.ink.bounds.maxY)
        let seen = try await provider("seen")["messages"] as! [[String: Any]]
        XCTAssertEqual(seen.map { $0["role"] as! String }, ["user", "assistant", "user"])
        let spoken = (canvas.accessibilityElements ?? []).compactMap { $0 as? UIAccessibilityElement }
        XCTAssertEqual(spoken.map(\.accessibilityLabel), [entry.replyText, second.replyText], "VoiceOver can read the replies")
        XCTAssertTrue(spoken.allSatisfy { $0.accessibilityFrame.height > 20 })
        keepPicture("conversation")
    }

    func testEveryStrokeOfThePageSurvivesRestart() async throws {
        write("What makes a good life?")
        try await askAndWait()
        write("Unfinished", at: 600)
        let ink = canvas.ink, reply = diary.conversation.orderedEntries[0].layout()
        begin()
        XCTAssertEqual(canvas.ink.strokes.count, ink.strokes.count)
        XCTAssertEqual(canvas.ink.bounds.maxY, ink.bounds.maxY, accuracy: 0.5)
        XCTAssertEqual(diary.conversation.orderedEntries[0].layout(), reply, "the reply is the same ink as before")
        XCTAssertTrue(diary.hasUnsentInk, "and only the unfinished part is still unsent")
        try await askAndWait()
        XCTAssertEqual(diary.conversation.orderedEntries.last?.text, "Unfinished")
    }

    func testAReplyThatDoesNotFitContinuesOnNewPages() async throws {
        let long = Array(repeating: "Patience is only courage that has learned to sit still.", count: 30).joined(separator: " ")
        try await provider("reply?text=" + long.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)
        preferences.animates = false
        write("What makes a good life?", at: 860)
        try await askAndWait()
        let entry = diary.conversation.orderedEntries[0]
        XCTAssertGreaterThan(entry.replyPages.count, 1)
        XCTAssertEqual(diary.pageCount, 1 + Set(entry.replyPages).subtracting([diary.conversation.orderedPages[0].id]).count)
        XCTAssertEqual(entry.layout().lines.map(\.text).joined(separator: " "), long)
        XCTAssertEqual(diary.pageIndex, diary.pageCount - 1, "the page turns with the pen")
        XCTAssertFalse(diary.pageIsBlank)
    }

    func testFailuresKeepThePageAndCanBeRetried() async throws {
        try await provider("mode?name=cut")
        write("What makes a good life?")
        let ink = canvas.ink
        try await askAndWait()
        let entry = diary.conversation.orderedEntries[0]
        XCTAssertEqual(entry.state, .interrupted)
        XCTAssertFalse(entry.replyText.isEmpty, "what arrived is kept")
        XCTAssertEqual(diary.notice?.action, .askAgain)

        for (mode, action) in [("busy", DiaryController.Notice.Action.askAgain), ("unauthorized", .askAgain), ("refuse", nil)] {
            try await provider("mode?name=\(mode)")
            diary.askAgain()
            try await wait(mode) { diary.phase == .idle }
            XCTAssertEqual(entry.state, .failed)
            XCTAssertEqual(diary.notice?.action, action, mode)
        }
        try await provider("mode?name=normal")
        diary.askAgain()
        try await wait("retry") { diary.phase == .idle }
        XCTAssertEqual(entry.state, .answered)
        XCTAssertEqual(entry.replyText, "You ask as though the answer were hiding.")
        XCTAssertEqual(diary.conversation.entries.count, 1)
        XCTAssertEqual(canvas.ink, ink)
    }

    func testAskingTwiceSendsOnce() async throws {
        write("What makes a good life?")
        diary.ask(); diary.ask(); diary.askAgain()
        try await wait("an answer") { diary.phase == .idle }
        XCTAssertEqual(diary.conversation.entries.count, 1)
        XCTAssertFalse(diary.canAsk)
        diary.ask()
        XCTAssertEqual(diary.phase, .idle)
    }

    func testUnreachableServerAndNoConnection() async throws {
        try preferences.connect(Connection(address: "http://127.0.0.1:9", token: "x")!)
        write("What makes a good life?")
        try await askAndWait()
        XCTAssertEqual(diary.conversation.entries[0].state, .failed)
        XCTAssertEqual(diary.notice?.action, .askAgain)

        preferences.disconnect()
        diary.startConversation()
        write("Hello again")
        diary.ask()
        XCTAssertEqual(diary.notice?.action, .connect)
        XCTAssertTrue(diary.hasUnsentInk, "nothing is spent on a question that could not be asked")
    }

    func testDoubtfulWritingIsConfirmedNotSent() async throws {
        let mark = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: (0..<40).map {
            let t = Double($0) / 4
            return PKStrokePoint(location: CGPoint(x: 200 + 40 * sin(t * 2.3), y: 300 + 50 * cos(t * 3.1)), timeOffset: t,
                                 size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }, creationDate: .now))
        diary.canvasInkDidChange(PKDrawing(strokes: [mark]))
        diary.ask()
        try await wait("a question to the writer") { diary.doubt != nil }
        XCTAssertTrue(diary.conversation.entries.isEmpty)
        XCTAssertTrue(diary.hasUnsentInk)
        diary.resolve(diary.doubt!, as: "It is a knot.")
        try await wait("an answer") { diary.phase == .idle }
        XCTAssertEqual(diary.conversation.entries.first?.text, "It is a knot.")

        // With help allowed, the server reads the image instead.
        preferences.allowsReadingHelp = true
        let second = PKStroke(ink: mark.ink, path: PKStrokePath(controlPoints: mark.path.map { $0 }, creationDate: .now),
                              transform: CGAffineTransform(translationX: 0, y: 400), mask: nil)
        diary.canvasInkDidChange(PKDrawing(strokes: [mark, second]))
        try await askAndWait()
        XCTAssertEqual(diary.conversation.orderedEntries.last?.text, "Tell me")
    }

    func testEarlierConversationsAndMemoriesReachTheModelOnlyWhenAllowed() async throws {
        let old = store.startConversation()
        let entry = Entry(text: "We argued about whether courage can be taught.", recognizedText: "", now: .now.addingTimeInterval(-8 * 86_400))
        entry.replyText = "It can be borrowed first."
        entry.state = .answered
        old.entries.append(entry)
        old.pages[0].hasInk = true
        store.context.insert(Memory(text: "Your sister is called Ana.", approved: true, conversationID: nil))
        store.context.insert(Memory(text: "UNAPPROVED", approved: false, conversationID: nil))
        try store.save()

        func context() async throws -> String {
            let messages = try await provider("seen")["messages"] as! [[String: Any]]
            return ((messages.last!["content"] as! [[String: Any]])[0]["text"] as! String)
        }
        diary.startConversation()
        write("Can courage be taught?")
        try await askAndWait()
        var told = try await context()
        XCTAssertTrue(told.contains("whether courage can be taught"), told)
        XCTAssertTrue(told.contains("called Ana"))
        XCTAssertFalse(told.contains("UNAPPROVED"))
        try await wait("a suggestion") { store.memories(approved: false).contains { $0.text == "You are testing an old book." } }

        preferences.remembers = false
        diary.startConversation()
        write("Can courage be taught?")
        try await askAndWait()
        told = try await context()
        XCTAssertTrue(told.contains("recall nothing"), told)
    }

    func testDeletingTheOpenConversationAndErasing() async throws {
        write("What makes a good life?")
        try await askAndWait()
        let doomed = diary.conversation
        store.context.insert(Memory(text: "From here", approved: true, conversationID: doomed.id))
        try diary.delete(doomed)
        XCTAssertTrue(store.conversations().isEmpty)
        XCTAssertTrue(store.memories(approved: true).isEmpty)
        XCTAssertTrue(diary.pageIsBlank)
        XCTAssertTrue(canvas.ink.strokes.isEmpty)
        write("Hello again")
        XCTAssertEqual(store.conversations().count, 1)
        try diary.eraseEverything()
        XCTAssertTrue(store.conversations().isEmpty)
    }

    func testLeavingMidReplyKeepsWhatWasWritten() async throws {
        try await provider("mode?name=slow")
        write("What makes a good life?")
        let first = diary.conversation
        diary.ask()
        try await wait("writing") { diary.phase == .writing }
        diary.startConversation()
        XCTAssertEqual(diary.phase, .idle)
        XCTAssertEqual(first.orderedEntries[0].state, .interrupted)
        diary.open(first)
        XCTAssertEqual(diary.notice?.action, .askAgain)
    }

    func testExports() async throws {
        write("What makes a good life?")
        try await askAndWait()
        let pdf = try XCTUnwrap(PDFDocument(url: Exporter.pdf(of: diary.conversation, preferences: preferences)))
        XCTAssertEqual(pdf.pageCount, 1)
        let image = pdf.page(at: 0)!.thumbnail(of: CGSize(width: 834, height: 1112), for: .mediaBox)
        let attachment = XCTAttachment(image: image)
        attachment.name = "pdf"; attachment.lifetime = .keepAlways
        add(attachment)
        let zip = try await Exporter.archive(of: store, preferences: preferences)
        XCTAssertGreaterThan(try Data(contentsOf: zip).count, 10_000)
        XCTAssertEqual(try Data(contentsOf: zip).prefix(2), Data("PK".utf8))
    }

    func testSearch() async throws {
        write("What makes a good life?")
        try await askAndWait()
        XCTAssertEqual(store.search("GOOD").count, 1)
        XCTAssertEqual(store.search("hiding").first?.excerpt, "You ask as though the answer were hiding.")
        XCTAssertTrue(store.search("zebra").isEmpty)
    }
}
