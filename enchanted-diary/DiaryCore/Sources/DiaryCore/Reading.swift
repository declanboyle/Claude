import Foundation

/// One line of handwriting as recognition saw it. Coordinates are from the top left, in any consistent unit.
public struct RecognizedLine: Sendable, Equatable {
    public var text: String
    public var confidence: Double
    public var x, y, width, height: Double
    public init(text: String, confidence: Double, x: Double, y: Double, width: Double, height: Double) {
        self.text = text; self.confidence = confidence
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    var middle: Double { y + height / 2 }
}

public struct Reading: Sendable, Equatable {
    public enum Verdict: Sendable, Equatable {
        /// Good enough to answer without asking.
        case clear
        /// Probably wrong somewhere. Confirm before answering.
        case doubtful
        /// Nothing usable was found.
        case illegible
    }
    public var text: String
    public var verdict: Verdict
    public init(text: String, verdict: Verdict) { self.text = text; self.verdict = verdict }

    /// Reads several pages of one entry as a whole. It is only as sure as its least sure page.
    public static func joining(_ readings: [Reading]) -> Reading {
        let text = readings.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
        if text.isEmpty { return Reading(text: "", verdict: .illegible) }
        return Reading(text: text, verdict: readings.allSatisfy { $0.verdict == .clear } ? .clear : .doubtful)
    }
}

public enum ReadingJudge {
    /// Assembles recognised lines into text and decides whether to trust it.
    /// `inkRead` is the share of the ink lying within those lines: words skipped by recognition leave no other trace.
    /// `isWord` should answer whether a lowercase word is in the dictionary.
    public static func judge(_ lines: [RecognizedLine], inkRead: Double = 1, isWord: (String) -> Bool) -> Reading {
        weigh(lines, inkRead: inkRead, isWord: isWord).reading
    }

    /// Settles between two looks at the same ink. A right reading comes out much the same however the ink is shown;
    /// an invented one rarely does. Where they differ by a word, the one made of real words is likelier.
    public static func judge(_ lines: [RecognizedLine], again: [RecognizedLine], inkRead: Double = 1, isWord: (String) -> Bool) -> Reading {
        let first = weigh(lines, inkRead: inkRead, isWord: isWord)
        guard first.reading.verdict == .clear else { return first.reading }
        let second = weigh(again, inkRead: 1, isWord: isWord)
        guard agree(first.reading.text, second.reading.text) else { return Reading(text: first.reading.text, verdict: .doubtful) }
        return second.unknown < first.unknown ? Reading(text: second.reading.text, verdict: .clear) : first.reading
    }

    private static func weigh(_ lines: [RecognizedLine], inkRead: Double, isWord: (String) -> Bool) -> (reading: Reading, unknown: Int) {
        let text = assemble(lines)
        guard text.contains(where: \.isLetter) || text.contains(where: \.isNumber) else {
            // A lone "?" or "!" is a perfectly good entry.
            let marks = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let isMark = !marks.isEmpty && marks.allSatisfy { "?!".contains($0) }
            return (Reading(text: marks, verdict: isMark && inkRead >= 0.85 ? .clear : marks.isEmpty ? .illegible : .doubtful), 0)
        }
        let letters = lines.reduce(0) { $0 + $1.text.count }
        let confidence = lines.reduce(0) { $0 + $1.confidence * Double($1.text.count) } / Double(max(letters, 1))

        // Recognition can be confidently wrong, so also ask whether these are words at all.
        // Capitalised words may be names, which no dictionary settles.
        let words = text.split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init)
        let shouted = text == text.uppercased()
        let checkable = words.enumerated().filter { index, word in
            word.count > 1 && (shouted || index == 0 || word.first?.isLowercase == true)
        }.map(\.element)
        let unknown = checkable.filter { !isWord($0.lowercased().replacingOccurrences(of: "’", with: "'")) }.count
        let unknownShare = checkable.isEmpty ? 0 : Double(unknown) / Double(checkable.count)

        // Too few letters for the space they fill means some were passed over. Capitals are naturally wide.
        let em = lines.reduce(0) { $0 + $1.width / max($1.height, 1) } / Double(max(letters, 1))
        let sparse = !shouted && letters >= 8 && em > 0.65

        let trusted = !sparse && confidence >= 0.4 && inkRead >= 0.85 && (unknownShare <= 0.2 || (unknown == 1 && checkable.count >= 3))
        return (Reading(text: text, verdict: trusted ? .clear : .doubtful), unknown)
    }

    /// Whether two readings have at least 70% of their words in common, or differ by one word in three or more.
    static func agree(_ a: String, _ b: String) -> Bool {
        func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let first = words(a)
        var second = words(b)
        let most = max(first.count, second.count)
        guard most > 0 else { return a == b }
        let shared = first.filter { word in
            guard let index = second.firstIndex(of: word) else { return false }
            second.remove(at: index)
            return true
        }.count
        return Double(shared) >= 0.7 * Double(most) || (most >= 3 && shared == most - 1)
    }

    /// The share of `points` on the ink that fall within, or just outside, a recognised line.
    public static func inkRead(_ points: [(x: Double, y: Double)], in lines: [RecognizedLine]) -> Double {
        guard !points.isEmpty else { return 1 }
        let read = points.filter { point in
            lines.contains { line in
                let slack = line.height * 0.35
                return point.x >= line.x - slack && point.x <= line.x + line.width + slack
                    && point.y >= line.y - slack && point.y <= line.y + line.height + slack
            }
        }
        return Double(read.count) / Double(points.count)
    }

    /// Puts lines in reading order, joining wrapped lines and keeping paragraph breaks.
    static func assemble(_ lines: [RecognizedLine]) -> String {
        var rows: [[RecognizedLine]] = []
        for line in lines.sorted(by: { $0.middle < $1.middle }) {
            // Fragments of one written line overlap vertically by more than half.
            if let last = rows.last, let anchor = last.first,
               abs(anchor.middle - line.middle) < min(anchor.height, line.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        guard !rows.isEmpty else { return "" }
        let middles = rows.map { row in row.map(\.middle).reduce(0, +) / Double(row.count) }
        let gaps = zip(middles.dropFirst(), middles).map { $0 - $1 }
        let usual = gaps.sorted().dropLast(gaps.count / 2).last ?? 0

        var out = ""
        for (i, row) in rows.enumerated() {
            let text = row.sorted { $0.x < $1.x }.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            if i > 0 {
                let newParagraph = rows.count > 2 && gaps[i - 1] > usual * 1.7
                if newParagraph {
                    out += "\n"
                } else if out.hasSuffix("-"), out.dropLast().last?.isLetter == true, text.first?.isLowercase == true {
                    out.removeLast()
                } else {
                    out += " "
                }
            }
            out += text
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
