import Foundation

/// One moment of the diary's pen: where it is, how wide a line it leaves, and when.
public struct InkPoint: Sendable, Equatable {
    public var x, y, width, time: Double
}

public struct InkStroke: Sendable, Equatable {
    public var points: [InkPoint]
    /// How far this stroke is washed out by a drying nib: 0 is full ink, 1 is palest.
    public var fade: Double
    public var start: Double { points.first?.time ?? 0 }
    public var end: Double { points.last?.time ?? 0 }
}

public struct InkLine: Sendable, Equatable {
    /// 0 is the page the reply starts on, 1 the page after it, and so on.
    public var page: Int
    public var baseline: Double
    public var text: String
    public var strokes: [InkStroke]
    public var start, end: Double
    public var minX, minY, maxX, maxY: Double
}

/// The part of a page that may be written on, in page points.
public struct WritingArea: Sendable, Equatable {
    public var left, right, top, bottom: Double
    public init(left: Double, right: Double, top: Double, bottom: Double) {
        self.left = left; self.right = right; self.top = top; self.bottom = bottom
    }
}

public struct ReplyLayout: Sendable, Equatable {
    public var lines: [InkLine]
    /// Seconds the pen needs at natural speed.
    public var duration: Double
    public init(lines: [InkLine] = [], duration: Double = 0) { self.lines = lines; self.duration = duration }

    public var pageCount: Int { (lines.last?.page ?? 0) + 1 }

    public func bottom(onPage page: Int) -> Double? {
        lines.filter { $0.page == page }.map(\.maxY).max()
    }
}

/// Lays out a reply as pen strokes.
///
/// The result depends only on its inputs, so a stored reply looks the same every
/// time it is opened. It is also built strictly left to right: laying out more of
/// the same text leaves everything already placed exactly where it was, which is
/// what lets the pen start before the whole reply has arrived.
public struct ReplyInk: Sendable {
    public var hand: PenHand
    /// Size of an em, in page points.
    public var size: Double
    public var penWidth: Double
    public var seed: UInt64

    public init(hand: PenHand, size: Double = 40, penWidth: Double = 1.7, seed: UInt64) {
        self.hand = hand; self.size = size; self.penWidth = penWidth; self.seed = seed
    }

    public var lineHeight: Double { size * 1.12 }
    /// Room needed above the first baseline for tall letters.
    var ascent: Double { size * (hand.ascent + 0.05) }
    var descent: Double { size * (hand.descent + 0.03) }

    /// The least height worth starting a reply in: two lines.
    public var minimumHeight: Double { ascent + lineHeight + descent }

    // Pen speed, in ems of travel per second, and pauses in seconds.
    private static let speed = 46.0
    private static let airSpeed = 85.0

    public func layout(_ text: String, first: WritingArea, following: WritingArea) -> ReplyLayout {
        var lines: [InkLine] = []
        var clock = 0.0
        var page = 0
        var area = first
        var baseline = area.top + ascent
        var glyphIndex: UInt64 = 0
        var wordIndex = 0

        // Too little room on the first page to hold even one line.
        if baseline + descent > area.bottom { page = 1; area = following; baseline = area.top + ascent }

        func nextLine(extra: Double) {
            baseline += lineHeight + extra
            if baseline + descent > area.bottom {
                page += 1
                area = following
                baseline = area.top + ascent
            }
        }

        for (paragraphIndex, words) in WritableText.paragraphs(text, for: hand).enumerated() {
            if paragraphIndex > 0 { nextLine(extra: size * 0.4); clock += 0.55 }
            var line = LineBuilder(ink: self, page: page, baseline: baseline, left: area.left, clock: clock)

            func finishLine() {
                if let done = line.finish() { lines.append(done) }
                clock = line.clock
            }

            for word in words {
                // Nobody writes to an exact right edge; vary where each line gives up.
                var limit = area.right - noise(UInt64(lines.count), 91) * size * 0.8
                var pieces = [word]
                if width(of: word) > limit - area.left { pieces = split(word, toFit: limit - area.left) }
                for piece in pieces {
                    let pieceWidth = width(of: piece)
                    let space = line.isEmpty ? 0 : spaceWidth(before: wordIndex)
                    if !line.isEmpty, line.x + space + pieceWidth > limit {
                        finishLine()
                        nextLine(extra: 0)
                        clock += 0.22
                        line = LineBuilder(ink: self, page: page, baseline: baseline, left: area.left, clock: clock)
                        limit = area.right - noise(UInt64(lines.count), 91) * size * 0.8
                    } else {
                        line.x += space
                    }
                    line.write(piece, glyphIndex: &glyphIndex, fade: fade(ofWord: wordIndex))
                    wordIndex += 1
                }
            }
            finishLine()
        }
        return ReplyLayout(lines: lines, duration: clock)
    }

    // MARK: Measuring

    /// Letters are spaced by their natural advance here; the per-letter variation averages out.
    func width(of word: String) -> Double {
        word.reduce(0) { $0 + (hand.glyphs[$1]?.advance ?? 0) } * size
    }

    private func spaceWidth(before word: Int) -> Double {
        size * (0.27 + 0.09 * noise(UInt64(word), 17))
    }

    private func split(_ word: String, toFit width: Double) -> [String] {
        var pieces: [String] = [], current = ""
        for character in word {
            if !current.isEmpty, self.width(of: current + String(character) + "-") > width * 0.95 {
                pieces.append(current + "-")
                current = ""
            }
            current.append(character)
        }
        return pieces + [current]
    }

    /// The nib is dipped every few dozen words and pales slightly in between.
    private func fade(ofWord word: Int) -> Double {
        var index = word, dip = 0
        while true {
            let reach = 22 + Int(noise(UInt64(dip), 53) * 18)
            if index < reach {
                let worn = Double(index) / Double(reach)
                return min(1, worn * worn * 0.8 + 0.2 * noise(UInt64(word), 29))
            }
            index -= reach
            dip += 1
        }
    }

    // MARK: Variation

    /// A repeatable value in 0..<1 for a position in the text.
    func noise(_ index: UInt64, _ channel: UInt64) -> Double {
        var z = seed &+ index &* 0x9E37_79B9_7F4A_7C15 &+ channel &* 0xD1B5_4A32_D192_ED03
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }

    /// The same, in -1...1.
    func sway(_ index: UInt64, _ channel: UInt64) -> Double { noise(index, channel) * 2 - 1 }

    // MARK: Writing a line

    private struct LineBuilder {
        let ink: ReplyInk
        let page: Int
        let baseline, left: Double
        var x: Double
        var clock: Double
        let start: Double
        var strokes: [InkStroke] = []
        var text = ""
        var pen: (x: Double, y: Double)?
        let slope, wander, phase: Double
        var isEmpty: Bool { text.isEmpty }

        init(ink: ReplyInk, page: Int, baseline: Double, left: Double, clock: Double) {
            self.ink = ink; self.page = page; self.baseline = baseline
            self.clock = clock; start = clock
            let key = UInt64((baseline * 8).rounded()) &+ UInt64(page) &* 100_003
            self.left = left + ink.noise(key, 1) * ink.size * 0.12
            x = self.left
            slope = ink.sway(key, 2) * 0.0035
            wander = ink.size * (0.012 + 0.012 * ink.noise(key, 3))
            phase = ink.noise(key, 4) * 2 * .pi
        }

        /// The line the writing actually sits on: nearly straight, never ruled.
        private func ground(at x: Double) -> Double {
            baseline + (x - left) * slope + sin(x / (ink.size * 4.3) + phase) * wander
        }

        mutating func write(_ word: String, glyphIndex: inout UInt64, fade: Double) {
            if !text.isEmpty { text += " "; clock += 0.03 }
            text += word
            for character in word {
                defer { glyphIndex += 1 }
                guard let glyph = ink.hand.glyphs[character] else { continue }
                draw(glyph, index: glyphIndex, fade: fade)
                switch character {
                case ",", ";", ":": clock += 0.14
                case ".", "?", "!", "…": clock += 0.34
                case "—", "–": clock += 0.1
                default: break
                }
            }
        }

        private mutating func draw(_ glyph: PenHand.Glyph, index: UInt64, fade: Double) {
            let size = ink.size
            // Every occurrence of a letter is written afresh: a slightly different
            // size and slant, bent by a gentle warp. The amounts are small enough
            // that joined letters still meet.
            let scaleX = size * (1 + 0.03 * ink.sway(index, 5))
            let scaleY = size * (1 + 0.04 * ink.sway(index, 6))
            let slant = 0.022 * ink.sway(index, 7)
            let lift = size * 0.008 * ink.sway(index, 8)
            let bend = 0.009
            let phaseX = ink.noise(index, 9) * 2 * .pi, phaseY = ink.noise(index, 10) * 2 * .pi
            let press = 1 + 0.1 * ink.sway(index, 11)

            for path in glyph.strokes {
                var placed = path.map { point -> (x: Double, y: Double) in
                    let bentX = point.x + bend * sin(point.y * 9 + phaseX)
                    let bentY = point.y + bend * sin(point.x * 9 + phaseY)
                    let px = x + (bentX - bentY * slant) * scaleX
                    return (px, ground(at: px) + bentY * scaleY + lift)
                }
                if placed.count == 1 { placed.append((placed[0].x + 0.4, placed[0].y + 0.2)) }
                guard let first = placed.first else { continue }
                if let pen { clock += hypot(first.x - pen.x, first.y - pen.y) / size / ReplyInk.airSpeed + 0.008 }

                var points: [InkPoint] = []
                points.reserveCapacity(placed.count)
                var width = 0.0
                for (i, p) in placed.enumerated() {
                    let next = placed[min(i + 1, placed.count - 1)], previous = placed[max(i - 1, 0)]
                    let dx = next.x - previous.x, dy = next.y - previous.y
                    let length = max(hypot(dx, dy), 1e-6)
                    // A flexible nib opens on the way down and closes on the way up.
                    let down = dy / length
                    let target = ink.penWidth * press * (0.78 + (down > 0 ? 0.55 : 0.22) * down)
                    width = i == 0 ? target : width + (target - width) * 0.45
                    if i > 0 {
                        clock += hypot(p.x - previous.x, p.y - previous.y) / size / ReplyInk.speed
                    }
                    points.append(InkPoint(x: p.x, y: p.y, width: width, time: clock))
                }
                // The pen lands and leaves lightly.
                if points.count > 4 {
                    points[0].width *= 0.7
                    points[points.count - 2].width *= 0.85
                    points[points.count - 1].width *= 0.6
                }
                strokes.append(InkStroke(points: points, fade: fade))
                pen = placed.last
            }
            x += glyph.advance * size * (1 + 0.025 * ink.sway(index, 12))
        }

        func finish() -> InkLine? {
            guard !strokes.isEmpty else { return nil }
            var line = InkLine(page: page, baseline: baseline, text: text, strokes: strokes, start: start, end: clock,
                               minX: .infinity, minY: .infinity, maxX: -.infinity, maxY: -.infinity)
            for point in strokes.lazy.flatMap(\.points) {
                line.minX = min(line.minX, point.x - point.width); line.maxX = max(line.maxX, point.x + point.width)
                line.minY = min(line.minY, point.y - point.width); line.maxY = max(line.maxY, point.y + point.width)
            }
            return line
        }
    }
}
