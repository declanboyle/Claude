import DiaryCore
import Observation
import PencilKit
import UIKit

/// Runs the open conversation: keeps its pages saved, asks the diary, and lets it write back.
@MainActor @Observable
final class DiaryController {
    enum Phase: Equatable {
        case idle
        /// Making out the handwriting.
        case reading
        /// Waiting for the diary's first words.
        case thinking
        /// The diary's pen is moving.
        case writing
    }

    /// A quiet line at the foot of the page, with at most one thing to do about it.
    struct Notice: Equatable {
        enum Action: Equatable { case askAgain, connect, save, review }
        var text: String
        var action: Action?
    }

    /// Writing the diary was unsure of, waiting for the writer to confirm.
    struct Doubt: Identifiable {
        let id = UUID()
        var image: UIImage?
        var reading: Reading
        fileprivate var captured: [Captured]
    }

    fileprivate struct Captured {
        let page: Page
        let ink: PKDrawing
    }

    private(set) var phase = Phase.idle
    private(set) var conversation: Conversation
    private(set) var pageIndex = 0
    private(set) var pageCount = 1
    private(set) var hasUnsentInk = false
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// The pen is on the page, or was a moment ago.
    private(set) var isWriterBusy = false
    private(set) var pageIsBlank = true
    var isErasing = false
    var notice: Notice?
    var doubt: Doubt?

    let store: DiaryStore
    let preferences: Preferences

    @ObservationIgnored private weak var canvas: PageCanvas?
    @ObservationIgnored private var page: Page
    @ObservationIgnored private var ink = PKDrawing()
    @ObservationIgnored private var inkIsDirty = false
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var live: Live?
    @ObservationIgnored private var clock: CADisplayLink?
    @ObservationIgnored private var layouts: [UUID: (text: String, layout: ReplyLayout)] = [:]

    /// A reply being written.
    private struct Live {
        let entry: Entry
        var layout = ReplyLayout(lines: [], duration: 0)
        var laidOutText = ""
        var time = -0.35
        var arrived = false
        var hurried = false
        var follows = true
        var line = -1
        var lastSave = Date.now
        var nextLayout = 0.0
        var failure: Notice?
    }

    init(store: DiaryStore, preferences: Preferences) {
        self.store = store
        self.preferences = preferences
        let conversation = store.latestConversation() ?? store.startConversation()
        self.conversation = conversation
        page = conversation.orderedPages.first ?? store.addPage(to: conversation, after: -1)
        try? store.save()
        open(conversation, page: conversation.openPage)
    }

    // MARK: Moving around

    func attach(_ canvas: PageCanvas) {
        self.canvas = canvas
        canvas.delegate = self
        display(animated: false)
    }

    func open(_ next: Conversation, page index: Int? = nil) {
        if next.id != conversation.id || live != nil { stopAsking() }
        flush()
        if next.id != conversation.id { notice = nil }
        conversation = next
        layouts = [:]
        if next.pages.isEmpty { _ = store.addPage(to: next, after: -1) }
        turn(to: index ?? next.openPage, animated: false)
        if let last = next.orderedEntries.last, last.state == .interrupted || last.state == .failed {
            notice = Notice(text: "The diary never finished answering.", action: .askAgain)
        }
    }

    func open(_ next: Conversation, showing pageID: UUID?) {
        open(next, page: next.orderedPages.firstIndex { $0.id == pageID })
    }

    func startConversation() {
        stopAsking()
        flush()
        open(conversation.isBlank ? conversation : store.startConversation(), page: 0)
        persist()
    }

    func delete(_ doomed: Conversation) throws {
        guard doomed.id == conversation.id else { return try store.delete(doomed) }
        letGo()
        try store.delete(doomed)
        takeUpLatest()
    }

    func eraseEverything() throws {
        letGo()
        try store.eraseEverything()
        takeUpLatest()
    }

    /// Stops using the open conversation, whose records are about to disappear.
    private func letGo() {
        stopAsking()
        flush()
        notice = nil
    }

    private func takeUpLatest() {
        let next = store.latestConversation() ?? store.startConversation()
        conversation = next
        open(next)
        persist()
    }

    func turn(to index: Int, animated: Bool = true) {
        flush()
        let pages = conversation.orderedPages
        let index = min(max(0, index), pages.count - 1)
        let forward = index >= pageIndex
        pageIndex = index
        pageCount = pages.count
        page = pages[index]
        conversation.openPage = index
        ink = page.drawing.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
        refreshState()
        display(animated: animated, forward: forward)
    }

    var canTurnForward: Bool { pageIndex + 1 < pageCount || !pageIsBlank }

    func turnForward() {
        live?.follows = false
        if pageIndex + 1 >= pageCount {
            guard !pageIsBlank else { return }
            _ = store.addPage(to: conversation, after: pageIndex)
        }
        turn(to: pageIndex + 1)
        persist()
    }

    func turnBack() {
        live?.follows = false
        if pageIndex > 0 { turn(to: pageIndex - 1) }
    }

    private func display(animated: Bool, forward: Bool = true) {
        guard let canvas else { return }
        let update = { [self] in
            canvas.show(ink: ink, replies: visibleReplies())
            canUndo = false; canRedo = false
            showThinkingDot()
        }
        if animated, !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: canvas, duration: 0.28, options: [.transitionCrossDissolve, .allowUserInteraction], animations: update)
        } else {
            update()
        }
    }

    private func refreshState() {
        hasUnsentInk = conversation.pages.contains { $0.hasUnsentInk }
        pageIsBlank = ink.strokes.isEmpty && !conversation.entries.contains { $0.replyPages.contains(page.id) }
    }

    // MARK: Saving

    private func inkChanged(_ new: PKDrawing) {
        guard new != ink else { return }
        ink = new
        inkIsDirty = true
        let ledger = StrokeLedger(data: page.ledger)
        page.hasUnsentInk = new.strokes.contains { !ledger.isSettled($0.path.creationDate) }
        refreshState()
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { flush() }
        }
    }

    /// Writes the open page to storage now.
    func flush() {
        saving?.cancel()
        guard inkIsDirty else { return }
        page.hasInk = !ink.strokes.isEmpty
        page.drawing = page.hasInk ? ink.dataRepresentation() : nil
        conversation.updatedAt = .now
        inkIsDirty = false
        persist()
    }

    private func persist() {
        do {
            try store.save()
            if notice?.action == .save { notice = nil }
        } catch {
            // The writing is still in memory. Say so, and keep trying with every change.
            notice = Notice(text: "This page could not be saved. Check that the iPad has free space.", action: .save)
        }
    }

    func trySavingAgain() {
        inkIsDirty = true
        flush()
    }

    func appWillLeave() {
        flush()
        live?.hurried = true
        persist()
    }

    // MARK: Asking

    var canAsk: Bool { phase == .idle && hasUnsentInk }

    /// Submits everything written since the last entry.
    func ask() {
        guard canAsk else { return }
        flush()
        guard preferences.connection != nil else {
            notice = Notice(text: "The diary is not connected yet.", action: .connect)
            return
        }
        let captured = conversation.orderedPages.filter(\.hasUnsentInk).compactMap { page -> Captured? in
            guard let data = page.drawing, let drawing = try? PKDrawing(data: data) else { return nil }
            let ledger = StrokeLedger(data: page.ledger)
            let fresh = drawing.strokes.filter { !ledger.isSettled($0.path.creationDate) }
            return fresh.isEmpty ? nil : Captured(page: page, ink: PKDrawing(strokes: fresh))
        }
        guard !captured.isEmpty else { return }
        notice = nil
        phase = .reading
        showThinkingDot()
        asking = Task { await read(captured) }
    }

    private func read(_ captured: [Captured]) async {
        var readings: [Reading] = []
        for part in captured {
            readings.append((try? await HandwritingReader.read(part.ink)) ?? Reading(text: "", verdict: .illegible))
        }
        var reading = Reading.joining(readings)
        if Task.isCancelled { return }

        // Vision is weakest on cursive. If the writer allows it, the AI looks at the writing itself.
        if reading.verdict != .clear, preferences.allowsReadingHelp, let connection = preferences.connection {
            let images = captured.compactMap { HandwritingReader.image(of: $0.ink, longestSide: 1800, scale: 2)?.pngData() }
            if images.count == captured.count, images.count <= 6,
               let help = try? await DiaryService(connection: connection).transcribe(pngPages: images) {
                let text = help.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { reading = Reading(text: text, verdict: help.legible ? .clear : .doubtful) }
            }
            if Task.isCancelled { return }
        }

        guard reading.verdict == .clear else {
            phase = .idle
            canvas?.showThinking(at: nil, color: .clear)
            let image = captured.first.flatMap { HandwritingReader.image(of: $0.ink, longestSide: 1600, scale: 2) }
            doubt = Doubt(image: image, reading: reading, captured: captured)
            return
        }
        submit(reading.text, readAs: reading.text, captured: captured)
    }

    /// The writer confirmed or corrected what was read.
    func resolve(_ doubt: Doubt, as text: String) {
        self.doubt = nil
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .idle, !text.isEmpty, !doubt.captured.isEmpty else { return }
        submit(text, readAs: doubt.reading.text, captured: doubt.captured)
    }

    private func submit(_ text: String, readAs recognized: String, captured: [Captured]) {
        for part in captured {
            var ledger = StrokeLedger(data: part.page.ledger)
            for stroke in part.ink.strokes { ledger.settle(stroke.path.creationDate) }
            part.page.ledger = ledger.data
            // Something may have been added while the entry was being read; that part is still unsent.
            let current = part.page === page ? ink : part.ink
            part.page.hasUnsentInk = current.strokes.contains { !ledger.isSettled($0.path.creationDate) }
        }
        let entry = Entry(text: text, recognizedText: recognized)
        conversation.entries.append(entry)
        conversation.updatedAt = .now
        // What has been said cannot be unsaid with the undo button.
        canvas?.forgetUndo()
        refreshState()
        persist()
        if let last = captured.last?.page, last !== page, let index = conversation.orderedPages.firstIndex(where: { $0 === last }) {
            turn(to: index)
        }
        answer(entry)
    }

    /// Asks again about the most recent entry, replacing whatever was written of a reply.
    func askAgain() {
        guard phase == .idle, let entry = conversation.orderedEntries.last else { return }
        guard preferences.connection != nil else {
            notice = Notice(text: "The diary is not connected yet.", action: .connect)
            return
        }
        notice = nil
        entry.clearReply()
        layouts[entry.id] = nil
        canvas?.show(replies: visibleReplies())
        answer(entry)
    }

    private func answer(_ entry: Entry) {
        guard let connection = preferences.connection else { return }
        entry.state = .asked
        phase = .thinking
        persist()
        showThinkingDot()
        UIAccessibility.post(notification: .announcement, argument: "The diary is thinking.")
        asking = Task {
            // Let a reply finish arriving if the app is closed meanwhile.
            let background = BackgroundTime()
            defer { background.end() }
            let service = DiaryService(connection: connection)
            let request = await request(for: entry)
            do {
                for try await piece in service.reply(to: request) {
                    try Task.checkCancellation()
                    if entry.replyText.isEmpty, piece.allSatisfy(\.isWhitespace) { continue }
                    entry.replyText += piece
                    entry.state = .answering
                    if live == nil { beginWriting(entry) }
                }
                try Task.checkCancellation()
                entry.replyAt = .now
                entry.state = .answered
                live?.arrived = true
                persist()
                if live == nil { finishAsking(with: Notice(text: "The diary had nothing to say.", action: .askAgain)) }
                await suggestMemories(from: entry, using: service)
            } catch is CancellationError {
                // Whoever cancelled has already tidied up.
            } catch {
                entry.state = entry.replyText.isEmpty ? .failed : .interrupted
                persist()
                let notice = Self.notice(for: error as? ServiceError ?? .unavailable)
                if live != nil { live?.arrived = true; live?.failure = notice } else { finishAsking(with: notice) }
            }
        }
    }

    private func finishAsking(with notice: Notice?) {
        phase = .idle
        // A question about memory may have arrived while the pen was still moving.
        if notice != nil || self.notice?.action != .review { self.notice = notice }
        canvas?.showThinking(at: nil, color: .clear)
    }

    /// Leaves the current question behind, for example because another conversation was opened.
    private func stopAsking() {
        asking?.cancel()
        asking = nil
        stopClock()
        canvas?.diaryIsWriting = false
        canvas?.showThinking(at: nil, color: .clear)
        if let entry = conversation.orderedEntries.last, entry.state == .asked || entry.state == .answering {
            entry.state = entry.replyText.isEmpty ? .failed : .interrupted
        }
        live = nil
        doubt = nil
        phase = .idle
    }

    private static func notice(for error: ServiceError) -> Notice {
        switch error {
        case .notConfigured: Notice(text: "The diary is not connected yet.", action: .connect)
        case .offline: Notice(text: "There is no internet connection. Your page is safe.", action: .askAgain)
        case .serverUnreachable: Notice(text: "The diary’s server could not be reached. Your page is safe.", action: .askAgain)
        case .wrongToken: Notice(text: "The diary’s server did not accept the access token.", action: .connect)
        case .providerCredentials: Notice(text: "The diary’s server has a problem with its AI credentials.", action: .askAgain)
        case .busy(let seconds?): Notice(text: "The diary needs a moment. Try again in \(seconds) seconds.", action: .askAgain)
        case .busy(nil): Notice(text: "The diary needs a moment. Try again shortly.", action: .askAgain)
        case .unavailable: Notice(text: "The diary could not answer just now. Your page is safe.", action: .askAgain)
        case .declined: Notice(text: "The diary would rather not answer this.", action: nil)
        case .interrupted: Notice(text: "The diary was interrupted.", action: .askAgain)
        }
    }

    // MARK: What the diary is told

    private func request(for entry: Entry) async -> ReplyRequest {
        let entries = conversation.orderedEntries.filter { $0.writtenAt <= entry.writtenAt }
        let turns = Turn.recent(entries.flatMap { [Turn(.writer, $0.text), Turn(.diary, $0 === entry ? "" : $0.replyText)] })
        let now = Date.now
        var memories: [String] = []
        var passages: [ReplyRequest.Passage] = []
        if preferences.remembers {
            memories = store.memories(approved: true).prefix(200).map { String($0.text.prefix(400)) }
            // Whatever no longer fits in the conversation itself can still be recalled from it.
            let past = store.pastExchanges(since: preferences.memoryHorizon, excluding: conversation,
                                           exceptEarliest: max(0, entries.count - (turns.count + 1) / 2))
            let text = entry.text
            let recalled = await Task.detached { Recall().passages(for: text, from: past, now: now) }.value
            passages = recalled.map { .init(date: Self.describe($0.date), writer: $0.writer, diary: $0.diary) }
        }
        return ReplyRequest(requestId: UUID(), now: Self.describe(now), personality: preferences.personality,
                            turns: turns, memories: memories, passages: passages)
    }

    private static func describe(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute().locale(Locale(identifier: "en_GB")))
    }

    private func suggestMemories(from entry: Entry, using service: DiaryService) async {
        guard preferences.remembers, !entry.replyText.isEmpty else { return }
        let known = (store.memories(approved: true) + store.memories(approved: false)).map { String($0.text.prefix(400)) }
        let suggestions = (try? await service.suggestMemories(
            writer: entry.text, diary: entry.replyText, now: Self.describe(entry.writtenAt), known: Array(known.prefix(400)))) ?? []
        // The page may have been closed, or memory switched off, in the meantime.
        guard !Task.isCancelled, preferences.remembers, let home = entry.conversation?.id else { return }
        for text in suggestions where !known.contains(text) {
            store.context.insert(Memory(text: text, approved: !preferences.asksBeforeRemembering, conversationID: home))
        }
        guard !suggestions.isEmpty else { return }
        persist()
        if preferences.asksBeforeRemembering, notice == nil {
            notice = Notice(text: "The diary would like to remember something.", action: .review)
        }
    }

    // MARK: Writing back

    private func bottomOfWriting(on page: Page, ink: PKDrawing) -> Double {
        var bottom = ink.strokes.isEmpty ? 0 : ink.bounds.maxY
        for entry in conversation.entries {
            guard let index = entry.replyPages.firstIndex(of: page.id) else { continue }
            bottom = max(bottom, layout(of: entry).bottom(onPage: index) ?? 0)
        }
        return bottom
    }

    private var replyStart: Double {
        let bottom = bottomOfWriting(on: page, ink: ink)
        return bottom == 0 ? Sheet.top : max(Sheet.top, bottom + Sheet.gap)
    }

    private func beginWriting(_ entry: Entry) {
        flush()
        entry.replyHand = preferences.hand
        entry.replyInk = preferences.diaryInk
        let start = replyStart
        let style = ReplyInk(hand: .named(entry.replyHand), size: Sheet.replySize, seed: 0)
        if start + style.minimumHeight > Sheet.bottom {
            // The writer filled the page. The diary answers at the top of the next one.
            entry.replyTop = Sheet.top
            entry.replyPages = [blankPage(after: pageIndex).id]
        } else {
            entry.replyTop = start
            entry.replyPages = [page.id]
        }
        live = Live(entry: entry)
        phase = .writing
        canvas?.diaryIsWriting = true
        let clock = CADisplayLink(target: ClockTarget { [weak self] in self?.tick($0) }, selector: #selector(ClockTarget.tick))
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
        clock.add(to: .main, forMode: .common)
        self.clock = clock
    }

    private func blankPage(after index: Int) -> Page {
        let pages = conversation.orderedPages
        if index + 1 < pages.count {
            let next = pages[index + 1]
            if !next.hasInk, !conversation.entries.contains(where: { $0.replyPages.contains(next.id) }) { return next }
        }
        let page = store.addPage(to: conversation, after: index)
        pageCount = conversation.pages.count
        return page
    }

    private func tick(_ elapsed: Double) {
        guard var live else { return }
        #if DEBUG
        ticks += 1
        #endif
        let entry = live.entry
        let writesSlowly = preferences.animates && !live.hurried && !UIAccessibility.isReduceMotionEnabled

        // Take in whatever has arrived since the last frame.
        // Laying out is the costly part, so it waits until the pen is about to need more.
        let needsMore = (preferences.animates || live.hurried) && live.layout.duration - live.time < 1.5
            && CACurrentMediaTime() > live.nextLayout
        let text = live.arrived ? entry.replyText : needsMore ? WritableText.settledPrefix(of: entry.replyText) : live.laidOutText
        if text != live.laidOutText {
            let began = CACurrentMediaTime()
            defer { live.nextLayout = CACurrentMediaTime() + max(0.12, 5 * (CACurrentMediaTime() - began)) }
            live.layout = entry.layout(of: text)
            live.laidOutText = text
            while entry.replyPages.count < live.layout.pageCount {
                let last = conversation.orderedPages.firstIndex { $0.id == entry.replyPages.last } ?? pageIndex
                entry.replyPages.append(blankPage(after: last).id)
            }
            self.live = live
            canvas?.show(replies: visibleReplies())
        }
        if live.arrived || Date.now.timeIntervalSince(live.lastSave) > 1 {
            if store.context.hasChanges { persist() }
            live.lastSave = .now
        }

        live.time = min(live.time + elapsed * preferences.pace.speed, live.layout.duration)
        if !writesSlowly { live.time = preferences.animates || live.arrived || live.hurried ? live.layout.duration : -1 }
        if live.time >= 0 { canvas?.showThinking(at: nil, color: .clear) }

        // Follow the pen, onto the next page if need be.
        let lines = live.layout.lines
        if live.time >= 0, let current = lines.firstIndex(where: { $0.end > live.time }) ?? lines.indices.last, current != live.line {
            live.line = current
            if live.follows {
                let line = lines[current]
                self.live = live
                if let target = conversation.orderedPages.firstIndex(where: { $0.id == entry.replyPages[line.page] }), target != pageIndex {
                    turn(to: target)
                }
                canvas?.reveal(from: line.minY, to: line.maxY)
            }
        }
        self.live = live
        canvas?.advance(entry.id, to: live.time)

        if live.arrived, live.time >= live.layout.duration { finishWriting() }
    }

    #if DEBUG
    /// For tests that need to say where the pen had got to.
    var penState: String {
        guard let live else { return "no pen" }
        return "pen at \(live.time) of \(live.layout.duration), \(live.layout.lines.count) lines, arrived \(live.arrived), \(ticks) ticks"
    }
    @ObservationIgnored private var ticks = 0
    #endif

    private func finishWriting() {
        guard let live else { return }
        stopClock()
        self.live = nil
        canvas?.diaryIsWriting = false
        finishAsking(with: live.failure ?? (live.layout.lines.isEmpty ? Notice(text: "The diary had nothing to say.", action: .askAgain) : nil))
        canvas?.show(replies: visibleReplies())
        refreshState()
        persist()
        UIAccessibility.post(notification: .announcement, argument: live.entry.replyText)
    }

    private func stopClock() {
        clock?.invalidate()
        clock = nil
    }

    private func layout(of entry: Entry) -> ReplyLayout {
        if let live, live.entry === entry { return live.layout }
        if let known = layouts[entry.id], known.text == entry.replyText { return known.layout }
        let layout = entry.layout()
        layouts[entry.id] = (entry.replyText, layout)
        return layout
    }

    private func visibleReplies() -> [ReplyInkView.Reply] {
        conversation.orderedEntries.compactMap { entry in
            guard let index = entry.replyPages.firstIndex(of: page.id) else { return nil }
            let isLive = live?.entry === entry
            let lines = layout(of: entry).lines.filter { $0.page == index }
            guard !lines.isEmpty else { return nil }
            return ReplyInkView.Reply(id: entry.id, text: lines.map(\.text).joined(separator: " "), lines: lines,
                                      color: entry.replyInk.color, time: isLive ? live?.time ?? .infinity : .infinity)
        }
    }

    private func showThinkingDot() {
        guard phase == .reading || phase == .thinking else { return }
        let start = replyStart
        canvas?.showThinking(at: min(start, Sheet.bottom - 30), color: preferences.diaryInk.color)
        canvas?.reveal(from: min(start, Sheet.bottom - 60), to: min(start + 60, Sheet.bottom))
    }

    // MARK: Tools

    var tool: PKTool {
        isErasing ? PKEraserTool(.bitmap, width: 22) : PKInkingTool(.pen, color: preferences.penInk.color, width: preferences.penWidth)
    }

    func undo() { canvas?.undoInk() }
    func redo() { canvas?.redoInk() }

    /// The words of an entry were corrected after the fact.
    func correct(_ entry: Entry, to text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != entry.text else { return }
        entry.text = text
        persist()
    }
}

extension DiaryController: PageCanvasDelegate {
    func canvasInkDidChange(_ new: PKDrawing) { inkChanged(new) }

    func canvasPenIsDown(_ down: Bool) {
        settling?.cancel()
        if down {
            isWriterBusy = true
            if notice?.action != .save { notice = nil }
        } else {
            // Controls stay out of the way between words, and return when the writer pauses.
            settling = Task {
                try? await Task.sleep(for: .milliseconds(900))
                if !Task.isCancelled { isWriterBusy = false }
            }
        }
    }

    func canvasSawPencil() { if !preferences.hasUsedPencil { preferences.hasUsedPencil = true } }
    func canvasWasTapped() { live?.hurried = true }
    func canvasWasSwiped(forward: Bool) { if !isWriterBusy { forward ? turnForward() : turnBack() } }
    func canvasPencilWasTapped() { isErasing.toggle() }
    func canvasUndoStateDidChange() {
        canUndo = canvas?.canUndo ?? false
        canRedo = canvas?.canRedo ?? false
    }
}

@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() } }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Lets a display link call a closure without keeping its owner alive.
private final class ClockTarget: NSObject {
    private let action: (Double) -> Void
    init(_ action: @escaping (Double) -> Void) { self.action = action }
    private var last: CFTimeInterval?
    /// Counts the time that really passed, so the pen keeps its pace when frames are dropped, but does not leap after a stall.
    @objc func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        action(min(now - (last ?? now), 0.25))
        last = now
    }
}
