import Foundation

/// A style of handwriting: for every character, the path a pen takes to write it.
public struct PenHand: Sendable {
    public struct Glyph: Sendable {
        /// Distance to the next character, in ems.
        public let advance: Double
        /// Pen strokes, in ems, with y pointing down and 0 on the baseline.
        public let strokes: [[Point]]
    }

    public struct Point: Sendable, Equatable {
        public var x, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    public enum ID: String, CaseIterable, Codable, Sendable {
        case correspondent, copperplate, chancery, scholar
    }

    public let id: ID
    let glyphs: [Character: Glyph]
    /// How far the tallest and deepest letters reach from the baseline, in ems.
    let ascent, descent: Double

    public func canWrite(_ character: Character) -> Bool { glyphs[character] != nil }

    // MARK: Loading

    private struct File: Decodable {
        struct Glyph: Decodable { let a: Double; let s: [[Double]] }
        let size: Double
        let unitsPerEm: Double
        let glyphs: [String: Glyph]
    }

    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var hands: [ID: PenHand] = [:]
        func hand(_ id: ID) -> PenHand {
            lock.lock(); defer { lock.unlock() }
            if let hand = hands[id] { return hand }
            let hand = PenHand.read(id)
            hands[id] = hand
            return hand
        }
    }

    public static func named(_ id: ID) -> PenHand { cache.hand(id) }

    private static func read(_ id: ID) -> PenHand {
        // The files ship inside the bundle, so failing to read one is a build error, not a runtime condition.
        let url = Bundle.module.url(forResource: id.rawValue, withExtension: "json", subdirectory: "Hands")!
        let file = try! JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        let scale = file.size / file.unitsPerEm
        var glyphs: [Character: Glyph] = [:]
        for (key, glyph) in file.glyphs {
            guard let character = key.first else { continue }
            glyphs[character] = Glyph(
                advance: glyph.a * scale,
                strokes: glyph.s.map { flat in
                    stride(from: 0, to: flat.count - 1, by: 2).map { Point(flat[$0] * scale, -flat[$0 + 1] * scale) }
                }
            )
        }
        let heights = glyphs.filter { $0.key.isLetter && $0.key.isASCII }.values.flatMap(\.strokes).joined().map(\.y)
        return PenHand(id: id, glyphs: glyphs, ascent: -(heights.min() ?? -0.8), descent: heights.max() ?? 0.3)
    }
}
