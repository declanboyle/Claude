import Foundation

/// Remembers which pen strokes already belong to a submitted entry.
///
/// Strokes are recognised by the moment they were begun, which survives saving,
/// partial erasing and undo. A clock comparison ("newer than the last entry")
/// would be simpler but would lose writing if the iPad's clock ever moved back.
public struct StrokeLedger: Codable, Equatable, Sendable {
    private var marks: Set<Int64>

    public init() { marks = [] }

    private static func mark(_ date: Date) -> Int64 { Int64((date.timeIntervalSinceReferenceDate * 1000).rounded()) }

    public mutating func settle(_ date: Date) { marks.insert(Self.mark(date)) }

    public func isSettled(_ date: Date) -> Bool {
        let mark = Self.mark(date)
        // Allow for a stored date coming back rounded the other way.
        return marks.contains(mark) || marks.contains(mark - 1) || marks.contains(mark + 1)
    }

    public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
    public init(data: Data?) {
        self = data.flatMap { try? JSONDecoder().decode(StrokeLedger.self, from: $0) } ?? StrokeLedger()
    }
}
