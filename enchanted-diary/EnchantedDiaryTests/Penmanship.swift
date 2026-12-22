import DiaryCore
import PencilKit
import UIKit
@testable import EnchantedDiary

/// Writes as a person might, producing real PencilKit strokes.
/// The line is an even width: PencilKit draws a pen thinner than about two points as almost nothing.
enum Penmanship {
    static func write(_ text: String, hand: PenHand.ID = .scholar, at top: Double = 100, size: Double = 52, seed: UInt64 = 3,
                      begun: Date = .now) -> PKDrawing {
        let area = WritingArea(left: 80, right: 760, top: top, bottom: 5_000)
        let layout = ReplyInk(hand: .named(hand), size: size, penWidth: 2.6, seed: seed).layout(text, first: area, following: area)
        let strokes = layout.lines.flatMap(\.strokes).map { stroke in
            PKStroke(ink: PKInk(.pen, color: DiaryInk.charcoal.color), path: PKStrokePath(controlPoints: stroke.points.map {
                PKStrokePoint(location: CGPoint(x: $0.x, y: $0.y), timeOffset: $0.time - stroke.start,
                              size: CGSize(width: 3.6, height: 3.6), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }, creationDate: begun.addingTimeInterval(stroke.start)))
        }
        return PKDrawing(strokes: strokes)
    }
}
