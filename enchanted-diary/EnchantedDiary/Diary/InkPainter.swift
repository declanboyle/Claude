import DiaryCore
import UIKit

/// Puts the diary's pen strokes on a surface. Used on the page, in exports and in previews.
enum InkPainter {
    /// Draws the part of `line` written by `time`, leaving out strokes that miss `clip`.
    static func draw(_ line: InkLine, until time: Double = .infinity, color: UIColor, paper: UIColor,
                     in context: CGContext, clip: CGRect = .infinite) {
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in line.strokes {
            guard stroke.start <= time else { break }
            guard clip.isInfinite || bounds(of: stroke.points[...]).intersects(clip) else { continue }
            // Faded ink is mixed with the paper rather than made transparent, so crossing strokes do not darken.
            context.setStrokeColor(color.mixed(with: paper, by: stroke.fade * 0.2).cgColor)
            for (from, to) in zip(stroke.points, stroke.points.dropFirst()) {
                guard from.time <= time else { break }
                var end = CGPoint(x: to.x, y: to.y)
                if to.time > time {
                    let part = (time - from.time) / max(to.time - from.time, 1e-6)
                    end = CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
                }
                context.setLineWidth((from.width + to.width) / 2)
                context.move(to: CGPoint(x: from.x, y: from.y))
                context.addLine(to: end)
                context.strokePath()
            }
        }
    }

    static func bounds(of points: ArraySlice<InkPoint>) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -3, dy: -3)
    }
}

extension UIColor {
    func mixed(with other: UIColor, by amount: Double) -> UIColor {
        var a = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0)), b = a, alpha = CGFloat(0)
        getRed(&a.r, green: &a.g, blue: &a.b, alpha: &alpha)
        other.getRed(&b.r, green: &b.g, blue: &b.b, alpha: &alpha)
        return UIColor(red: a.r + (b.r - a.r) * amount, green: a.g + (b.g - a.g) * amount, blue: a.b + (b.b - a.b) * amount, alpha: 1)
    }
}

/// One written line, able to show itself partly written.
final class InkLineLayer: CALayer {
    private(set) var line: InkLine?
    private var color = UIColor.black, paper = UIColor.white
    private var time = Double.infinity

    func show(_ line: InkLine, color: UIColor, paper: UIColor, time: Double, scale: CGFloat) {
        let same = self.line == line && self.color == color && self.paper == paper
        if same, contentsScale == scale { advance(to: time); return }
        self.line = line; self.color = color; self.paper = paper; self.time = time
        contentsScale = scale
        frame = CGRect(x: line.minX, y: line.minY, width: line.maxX - line.minX, height: line.maxY - line.minY).insetBy(dx: -4, dy: -4).integral
        setNeedsDisplay()
    }

    /// Moves the pen forward, repainting only where new ink fell.
    func advance(to newTime: Double) {
        guard let line, newTime != time else { return }
        let (from, to) = (min(time, newTime), max(time, newTime))
        time = newTime
        var dirty = CGRect.null
        for stroke in line.strokes where stroke.end >= from && stroke.start <= to {
            dirty = dirty.union(InkPainter.bounds(of: stroke.points[...]))
        }
        if !dirty.isNull { setNeedsDisplay(dirty.offsetBy(dx: -frame.minX, dy: -frame.minY)) }
    }

    override func draw(in context: CGContext) {
        guard let line else { return }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        InkPainter.draw(line, until: time, color: color, paper: paper, in: context, clip: context.boundingBoxOfClipPath)
    }

    override func action(forKey event: String) -> CAAction? { nil }
}

/// The diary's side of the page.
final class ReplyInkView: UIView {
    struct Reply {
        var id: UUID
        var text: String
        var lines: [InkLine]
        var color: UIColor
        var time = Double.infinity
    }

    private var layers: [UUID: [InkLineLayer]] = [:]
    private var replies: [Reply] = []
    var paper = UIColor.white { didSet { if paper != oldValue { refresh() } } }
    var inkScale: CGFloat = 2 { didSet { if inkScale != oldValue { refresh() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ replies: [Reply]) {
        for id in layers.keys where !replies.contains(where: { $0.id == id }) {
            layers.removeValue(forKey: id)?.forEach { $0.removeFromSuperlayer() }
        }
        self.replies = replies
        refresh()
    }

    /// The replies as VoiceOver should meet them. The page offers these itself, since this view lies beneath the canvas.
    func spokenReplies(in container: UIView) -> [UIAccessibilityElement] {
        replies.map { reply in
            let element = SpokenReply(accessibilityContainer: container)
            element.view = self
            element.area = reply.lines.reduce(CGRect.null) {
                $0.union(CGRect(x: $1.minX, y: $1.minY, width: $1.maxX - $1.minX, height: $1.maxY - $1.minY))
            }
            element.accessibilityLabel = reply.text
            element.accessibilityIdentifier = "diary-reply"
            element.accessibilityTraits = .staticText
            return element
        }
    }

    /// Works out its frame when asked, so that it stays right as the page scrolls.
    private final class SpokenReply: UIAccessibilityElement {
        weak var view: UIView?
        var area = CGRect.null
        override var accessibilityFrame: CGRect {
            get { view.map { UIAccessibility.convertToScreenCoordinates(area, in: $0) } ?? .zero }
            set {}
        }
    }

    func advance(_ id: UUID, to time: Double) {
        guard let index = replies.firstIndex(where: { $0.id == id }) else { return }
        replies[index].time = time
        layers[id]?.forEach { $0.advance(to: time) }
    }

    private func refresh() {
        for reply in replies {
            var existing = layers[reply.id] ?? []
            while existing.count > reply.lines.count { existing.removeLast().removeFromSuperlayer() }
            while existing.count < reply.lines.count {
                let layer = InkLineLayer()
                self.layer.addSublayer(layer)
                existing.append(layer)
            }
            for (layer, line) in zip(existing, reply.lines) {
                layer.show(line, color: reply.color, paper: paper, time: reply.time, scale: inkScale)
            }
            layers[reply.id] = existing
        }
    }
}
