import XCTest
@testable import EnchantedDiary

@MainActor
final class StoreTests: XCTestCase {
    /// On disk, through a real close and reopen, with a reply cut off by the app being killed.
    func testReopensFromDiskAndRecovers() throws {
        try? FileManager.default.removeItem(at: DiaryStore.folder)
        defer { try? FileManager.default.removeItem(at: DiaryStore.folder) }
        let drawing = Penmanship.write("Kept").dataRepresentation()
        try autoreleasepool {
            let store = try DiaryStore()
            let conversation = store.startConversation()
            conversation.pages[0].drawing = drawing
            conversation.pages[0].hasInk = true
            let half = Entry(text: "a", recognizedText: "a")
            half.replyText = "Half an ans"; half.state = .answering
            conversation.entries.append(half)
            conversation.entries.append(Entry(text: "b", recognizedText: "b"))
            try store.save()
        }
        let reopened = try DiaryStore()
        let conversation = try XCTUnwrap(reopened.conversations().first)
        XCTAssertEqual(conversation.pages[0].drawing, drawing)
        XCTAssertEqual(conversation.orderedEntries.map(\.state), [.interrupted, .failed])
        XCTAssertEqual(conversation.orderedEntries[0].replyText, "Half an ans")
    }

    func testInsertingAPageKeepsOrder() throws {
        let store = try DiaryStore(inMemory: true)
        let conversation = store.startConversation()
        let last = store.addPage(to: conversation, after: 0)
        let middle = store.addPage(to: conversation, after: 0)
        XCTAssertEqual(conversation.orderedPages.map(\.id), [conversation.orderedPages[0].id, middle.id, last.id])
        XCTAssertEqual(conversation.orderedPages.map(\.number), [0, 1, 2])
    }

    func testBlankConversationsAreNotKept() throws {
        let store = try DiaryStore(inMemory: true)
        _ = store.startConversation()
        _ = store.startConversation()
        XCTAssertTrue(store.conversations().isEmpty)
    }

    func testExcerptsStartNearTheMatch() {
        let text = String(repeating: "word ", count: 40) + "kettle on the stove"
        let excerpt = DiaryStore.excerpt(of: text, around: "kettle")
        XCTAssertTrue(excerpt.hasPrefix("…word")); XCTAssertLessThan(excerpt.count, 70)
        XCTAssertEqual(DiaryStore.excerpt(of: "a kettle", around: "kettle"), "a kettle")
    }

    func testTokenStaysInTheKeychain() throws {
        try Keychain.setToken("secret"); XCTAssertEqual(Keychain.token(), "secret")
        try Keychain.setToken("other"); XCTAssertEqual(Keychain.token(), "other")
        try Keychain.setToken(nil); XCTAssertNil(Keychain.token())
    }
}
