import Foundation

/// One earlier exchange the diary may look back on.
public struct PastExchange: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var conversation: UUID
    public var date: Date
    public var writer: String
    public var diary: String
    public init(id: UUID, conversation: UUID, date: Date, writer: String, diary: String) {
        self.id = id; self.conversation = conversation; self.date = date; self.writer = writer; self.diary = diary
    }
}

/// Finds earlier pages that bear on a new entry. Runs entirely on the iPad.
public struct Recall: Sendable {
    public var calendar: Calendar
    public var characterBudget = 6_000
    public var limit = 6

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    /// The most relevant exchanges, oldest first.
    public func passages(for entry: String, from past: [PastExchange], now: Date) -> [PastExchange] {
        guard !past.isEmpty else { return [] }
        let windows = Self.timeWindows(in: entry, now: now, calendar: calendar)
        let terms = Set(Self.terms(in: entry))
        let documents = past.map { Self.terms(in: $0.writer + " " + $0.diary) }

        var frequency: [String: Int] = [:]
        for document in documents { for term in Set(document) where terms.contains(term) { frequency[term, default: 0] += 1 } }
        let average = Double(documents.reduce(0) { $0 + $1.count }) / Double(documents.count)

        var scores: [(index: Int, score: Double)] = []
        for (i, document) in documents.enumerated() {
            var score = 0.0
            for (term, seen) in frequency {
                let count = Double(document.lazy.filter { $0 == term }.count)
                guard count > 0 else { continue }
                let rarity = log(1 + (Double(past.count - seen) + 0.5) / (Double(seen) + 0.5))
                score += rarity * count * 2.2 / (count + 1.2 * (0.25 + 0.75 * Double(document.count) / max(average, 1)))
            }
            // "Last week" points at a time, whatever was discussed.
            if windows.contains(where: { $0.contains(past[i].date) }) { score += 4 }
            if score > 0 {
                // Of two equally relevant pages, prefer the fresher.
                let days = max(0, now.timeIntervalSince(past[i].date) / 86_400)
                scores.append((i, score * (0.85 + 0.15 * exp(-days / 60))))
            }
        }
        // A single common word in common is not a memory.
        let best = scores.map(\.score).max() ?? 0
        var chosen = scores.filter { $0.score >= max(0.45, best * 0.3) }.sorted { $0.score > $1.score }.prefix(limit).map(\.index)

        // Someone who wrote recently expects not to be met as a stranger.
        if let latest = past.indices.max(by: { past[$0].date < past[$1].date }), !chosen.contains(latest),
           now.timeIntervalSince(past[latest].date) < 14 * 86_400 {
            chosen.append(latest)
        }

        var budget = characterBudget
        var kept: [PastExchange] = []
        for index in chosen {
            var exchange = past[index]
            exchange.writer = Self.clip(exchange.writer, to: 1_200)
            exchange.diary = Self.clip(exchange.diary, to: 800)
            let cost = exchange.writer.count + exchange.diary.count
            guard cost <= budget else { continue }
            budget -= cost
            kept.append(exchange)
        }
        return kept.sorted { $0.date < $1.date }
    }

    static func clip(_ text: String, to length: Int) -> String {
        text.count <= length ? text : text.prefix(length) + "…"
    }

    // MARK: Words

    private static let ignored: Set<String> = Set("""
    a about above after again all also always am an and any are as at be because been before being below between both but by \
    can could did do does doing don down during each even ever every few for from get getting go going got had has have having \
    he her here hers him his how i if in into is it its just know last let like ll lot m make many me might more most much must \
    my myself never no nor not now of off on once one only or other our out over own re really s said same say see she should \
    so some something still such t than that the their them then there these they thing things think thinking thought this \
    those through time to today too under until up us ve very want was way we week well went were what when where which while \
    who why will with would write writing wrote yes yesterday yet you your conversation talked discussed told remember diary
    """.split { $0 == " " || $0 == "\n" }.map(String.init))

    static func terms(in text: String) -> [String] {
        text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map { word -> String in
                let base = word.split(separator: "'").first.map(String.init) ?? ""
                return base
            }
            .filter { $0.count > 1 && !ignored.contains($0) }
            .map(stem)
    }

    /// Folds the commonest English endings, so that "painted" finds "painting".
    static func stem(_ word: String) -> String {
        for (ending, replacement) in [("ies", "y"), ("ing", ""), ("ed", ""), ("es", ""), ("s", "")] {
            guard word.hasSuffix(ending), word.count - ending.count >= 3, !word.hasSuffix("ss") else { continue }
            var base = String(word.dropLast(ending.count)) + replacement
            if base.count > 3, let last = base.last, base.dropLast().last == last, !"lsz".contains(last) { base.removeLast() }
            if base.hasSuffix("e"), base.count > 3 { base.removeLast() }
            return base
        }
        return word.count > 3 && word.hasSuffix("e") ? String(word.dropLast()) : word
    }

    // MARK: Times

    static func timeWindows(in text: String, now: Date, calendar: Calendar) -> [Range<Date>] {
        let text = " " + text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
        func has(_ phrase: String) -> Bool { text.contains(" \(phrase) ") }
        var windows: [Range<Date>] = []

        if has("yesterday") || has("last night") { windows.append(day(-1)..<day(0)) }
        if has("this morning") || has("earlier today") { windows.append(day(0)..<now) }
        if has("the other day") || has("a few days ago") || has("recently") { windows.append(day(-7)..<day(0)) }
        // People say "last week" loosely: anything from the previous calendar week up to seven days ago.
        if has("last week") || has("a week ago"), let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start {
            let start = calendar.date(byAdding: .day, value: -7, to: thisWeek)!
            windows.append(start..<max(thisWeek, day(-5)))
        }
        if has("last month") || has("a month ago"), let thisMonth = calendar.dateInterval(of: .month, for: now)?.start {
            windows.append(calendar.date(byAdding: .month, value: -1, to: thisMonth)!..<thisMonth)
        }
        if has("last year"), let thisYear = calendar.dateInterval(of: .year, for: now)?.start {
            windows.append(calendar.date(byAdding: .year, value: -1, to: thisYear)!..<thisYear)
        }

        let numbers = ["two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10]
        let words = text.split(separator: " ").map(String.init)
        for (i, word) in words.enumerated() where word == "ago" && i >= 2 {
            guard let count = Int(words[i - 2]) ?? numbers[words[i - 2]], (1...400).contains(count) else { continue }
            switch words[i - 1] {
            case "day", "days": windows.append(day(-count - 1)..<day(-count + 2))
            case "week", "weeks": windows.append(day(-count * 7 - 5)..<day(-count * 7 + 5))
            case "month", "months":
                let middle = calendar.date(byAdding: .month, value: -count, to: today)!
                windows.append(middle.addingTimeInterval(-18 * 86_400)..<middle.addingTimeInterval(18 * 86_400))
            default: break
            }
        }

        let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        for (index, name) in weekdays.enumerated() where has("on \(name)") || has("last \(name)") {
            var back = (calendar.component(.weekday, from: now) - (index + 1) + 7) % 7
            if back == 0 { back = 7 }
            windows.append(day(-back)..<day(-back + 1))
        }
        return windows
    }
}
