import DiaryCore
import Foundation
import SwiftData

/// All reading and writing of saved diary data.
@MainActor
final class DiaryStore {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    static var folder: URL { URL.applicationSupportDirectory.appending(path: "Diary", directoryHint: .isDirectory) }

    init(inMemory: Bool = false) throws {
        let schema = Schema([Conversation.self, Page.self, Entry.self, Memory.self])
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        } else {
            // Files made in this folder inherit its protection: encrypted and closed while the iPad is locked,
            // except that a save already under way may finish.
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: Self.folder.path)
            configuration = ModelConfiguration(schema: schema, url: Self.folder.appending(path: "Diary.store"), cloudKitDatabase: .none)
        }
        container = try ModelContainer(for: schema, configurations: configuration)
        container.mainContext.autosaveEnabled = false
        recoverInterruptedReplies()
    }

    func save() throws { if context.hasChanges { try context.save() } }

    private func all<T: PersistentModel>(_ sort: SortDescriptor<T>, where predicate: Predicate<T>? = nil) -> [T] {
        (try? context.fetch(FetchDescriptor(predicate: predicate, sortBy: [sort]))) ?? []
    }

    /// The app was closed while the diary was answering. Keep what arrived and let the writer ask again.
    private func recoverInterruptedReplies() {
        for entry in all(SortDescriptor(\Entry.writtenAt)) where entry.state == .asked || entry.state == .answering {
            entry.state = entry.replyText.isEmpty ? .failed : .interrupted
        }
        try? save()
    }

    // MARK: Conversations

    /// Most recent first, leaving out any that were opened but never written in.
    func conversations() -> [Conversation] {
        all(SortDescriptor(\Conversation.updatedAt, order: .reverse)).filter { !$0.isBlank }
    }

    func latestConversation() -> Conversation? {
        all(SortDescriptor(\Conversation.updatedAt, order: .reverse)).first
    }

    func startConversation() -> Conversation {
        for blank in all(SortDescriptor(\Conversation.updatedAt)) where blank.isBlank { context.delete(blank) }
        let conversation = Conversation()
        context.insert(conversation)
        conversation.pages.append(Page(number: 0))
        return conversation
    }

    func delete(_ conversation: Conversation) throws {
        let id = conversation.id
        for memory in all(SortDescriptor(\Memory.createdAt)) where memory.conversationID == id { context.delete(memory) }
        context.delete(conversation)
        try save()
    }

    func addPage(to conversation: Conversation, after index: Int) -> Page {
        for page in conversation.pages where page.number > index { page.number += 1 }
        let page = Page(number: index + 1)
        conversation.pages.append(page)
        return page
    }

    struct SearchResult: Identifiable {
        let conversation: Conversation
        let excerpt: String
        /// The page to open, if the match was in a particular entry.
        let page: UUID?
        var id: UUID { conversation.id }
    }

    func search(_ query: String) -> [SearchResult] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let matches = all(SortDescriptor(\Entry.writtenAt, order: .reverse), where: #Predicate {
            $0.text.localizedStandardContains(query) || $0.replyText.localizedStandardContains(query)
        })
        var seen = Set<UUID>()
        return matches.compactMap { entry in
            guard let conversation = entry.conversation, seen.insert(conversation.id).inserted else { return nil }
            let source = entry.text.localizedStandardContains(query) ? entry.text : entry.replyText
            return SearchResult(conversation: conversation, excerpt: Self.excerpt(of: source, around: query), page: entry.replyPages.first)
        }
    }

    static func excerpt(of text: String, around query: String) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let match = flat.localizedStandardRange(of: query) else { return flat }
        guard flat.distance(from: flat.startIndex, to: match.lowerBound) > 50 else { return flat }
        let start = flat.index(match.lowerBound, offsetBy: -40)
        let word = flat[start...].firstIndex(of: " ").map(flat.index(after:)) ?? start
        return "…" + flat[word...]
    }

    // MARK: Memory

    func memories(approved: Bool) -> [Memory] {
        all(SortDescriptor(\Memory.createdAt, order: .reverse), where: #Predicate { $0.approved == approved })
    }

    /// Every earlier exchange the diary is allowed to look back on.
    func pastExchanges(since horizon: Date, excluding conversation: Conversation, exceptEarliest earliest: Int) -> [PastExchange] {
        let dropped = Set(conversation.orderedEntries.prefix(earliest).map(\.id))
        let current = conversation.id
        return all(SortDescriptor(\Entry.writtenAt), where: #Predicate { $0.writtenAt > horizon }).compactMap { entry in
            guard let home = entry.conversation?.id, home != current || dropped.contains(entry.id) else { return nil }
            return PastExchange(id: entry.id, conversation: home, date: entry.writtenAt, writer: entry.text, diary: entry.replyText)
        }
    }

    func forgetEverything() throws {
        for memory in all(SortDescriptor(\Memory.createdAt)) { context.delete(memory) }
        try save()
    }

    func eraseEverything() throws {
        for conversation in all(SortDescriptor(\Conversation.startedAt)) { context.delete(conversation) }
        try forgetEverything()
    }
}
