import DiaryCore
import Foundation
import SwiftData

/// One sitting with the diary: some pages, and what was said on them.
@Model
final class Conversation {
    @Attribute(.unique) var id: UUID
    var startedAt: Date
    var updatedAt: Date
    /// The page that was open last, so the diary reopens where it was left.
    var openPage: Int
    @Relationship(deleteRule: .cascade, inverse: \Page.conversation) var pages: [Page]
    @Relationship(deleteRule: .cascade, inverse: \Entry.conversation) var entries: [Entry]

    init(now: Date = .now) {
        id = UUID(); startedAt = now; updatedAt = now; openPage = 0; pages = []; entries = []
    }

    var orderedPages: [Page] { pages.sorted { $0.number < $1.number } }
    var orderedEntries: [Entry] { entries.sorted { $0.writtenAt < $1.writtenAt } }
    var isBlank: Bool { entries.isEmpty && !pages.contains(where: \.hasInk) }
}

@Model
final class Page {
    @Attribute(.unique) var id: UUID
    var number: Int
    /// The writer's own strokes, exactly as PencilKit recorded them.
    @Attribute(.externalStorage) var drawing: Data?
    /// Whether there is a drawing, answerable without loading it.
    var hasInk: Bool
    /// Which of those strokes belong to entries already submitted.
    var ledger: Data?
    /// Whether there is writing here the diary has not been asked about yet.
    var hasUnsentInk: Bool
    var conversation: Conversation?

    init(number: Int) {
        id = UUID(); self.number = number; hasInk = false; hasUnsentInk = false
    }
}

/// Something the writer submitted, and the diary's reply to it.
///
/// The handwriting itself stays on the page. `text` is only what was read from it.
@Model
final class Entry {
    enum State: String, Codable {
        /// Submitted; no complete reply yet.
        case asked
        /// The reply is arriving. Found at launch, this means the app was closed partway.
        case answering
        case answered
        /// The reply stopped partway. What arrived is kept.
        case interrupted
        case failed
    }

    @Attribute(.unique) var id: UUID
    var writtenAt: Date
    /// What the entry says, including any correction by the writer.
    var text: String
    /// What recognition first made of it.
    var recognizedText: String
    private var stateName: String
    var conversation: Conversation?

    // The reply. Its look is fixed when it is written, as ink is.
    var replyText: String
    var replyAt: Date?
    var replyPages: [UUID]
    var replyTop: Double
    var replySeed: Int64
    private var replyHandName: String
    private var replyInkName: String

    init(text: String, recognizedText: String, now: Date = .now) {
        id = UUID(); writtenAt = now
        self.text = text; self.recognizedText = recognizedText
        stateName = State.asked.rawValue
        replyText = ""; replyPages = []; replyTop = 0
        replySeed = Int64.random(in: 1...Int64.max)
        replyHandName = PenHand.ID.correspondent.rawValue
        replyInkName = DiaryInk.blueBlack.rawValue
    }

    var state: State {
        get { State(rawValue: stateName) ?? .failed }
        set { stateName = newValue.rawValue }
    }
    var replyHand: PenHand.ID {
        get { PenHand.ID(rawValue: replyHandName) ?? .correspondent }
        set { replyHandName = newValue.rawValue }
    }
    var replyInk: DiaryInk {
        get { DiaryInk(rawValue: replyInkName) ?? .blueBlack }
        set { replyInkName = newValue.rawValue }
    }

    func clearReply() { replyText = ""; replyAt = nil; replyPages = []; replyTop = 0 }

    /// Lays the reply out. Always gives the same ink for the same entry.
    func layout(of text: String? = nil) -> ReplyLayout {
        ReplyInk(hand: .named(replyHand), size: Sheet.replySize, seed: UInt64(bitPattern: replySeed))
            .layout(text ?? replyText, first: Sheet.area(from: replyTop), following: Sheet.area(from: Sheet.top))
    }
}

/// A lasting fact about the writer. Used only once approved.
@Model
final class Memory {
    @Attribute(.unique) var id: UUID
    var text: String
    var createdAt: Date
    var approved: Bool
    /// Where it was learned, so that deleting that conversation deletes it too.
    var conversationID: UUID?

    init(text: String, approved: Bool, conversationID: UUID?, now: Date = .now) {
        id = UUID(); self.text = text; createdAt = now; self.approved = approved; self.conversationID = conversationID
    }
}

/// The size of a page in its own coordinates. Every iPad shows the same page, scaled to its width.
enum Sheet {
    static let width = 834.0, height = 1112.0
    static let margin = 72.0, top = 84.0, bottom = 1112.0 - 64
    static let replySize = 41.0
    /// Space between the writer's last line and the diary's first.
    static let gap = 22.0

    static func area(from top: Double) -> WritingArea {
        WritingArea(left: margin, right: width - margin, top: top, bottom: bottom)
    }
}
