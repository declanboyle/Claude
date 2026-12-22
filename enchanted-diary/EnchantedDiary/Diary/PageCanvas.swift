import DiaryCore
import PencilKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

@MainActor
protocol PageCanvasDelegate: AnyObject {
    func canvasInkDidChange(_ ink: PKDrawing)
    func canvasPenIsDown(_ down: Bool)
    func canvasSawPencil()
    func canvasWasTapped()
    func canvasWasSwiped(forward: Bool)
    func canvasUndoStateDidChange()
    func canvasPencilWasTapped()
}

/// One sheet of paper: the paper itself, the diary's ink, and on top the writer's PencilKit canvas.
///
/// The canvas owns scrolling and zoom. The sheet beneath, which holds everything
/// that is not the writer's ink, is kept aligned with it.
final class PageCanvas: UIView {
    weak var delegate: PageCanvasDelegate?

    private let grain = UIImageView()
    private let sheet = UIView()
    private let rules = RulingView()
    private let replies = ReplyInkView()
    private let thinkingDot = CALayer()
    private let canvas = PKCanvasView()
    private let undo = UndoManager()
    private var swipes: [UISwipeGestureRecognizer] = []
    private var skipTap: UITapGestureRecognizer!
    private var isLoading = false
    private var laidOutWidth = 0.0

    var ink: PKDrawing { canvas.drawing }

    override var undoManager: UndoManager? { undo }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        // Paper stays paper. Dark mode would make PencilKit invert the ink.
        overrideUserInterfaceStyle = .light

        grain.image = Self.grainTile.resizableImage(withCapInsets: .zero, resizingMode: .tile)
        grain.alpha = 0.05
        grain.isUserInteractionEnabled = false
        addSubview(grain)

        sheet.isUserInteractionEnabled = false
        sheet.layer.anchorPoint = .zero
        addSubview(sheet)
        sheet.addSubview(rules)
        sheet.addSubview(replies)
        thinkingDot.isHidden = true
        thinkingDot.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
        thinkingDot.cornerRadius = 3.5
        sheet.layer.addSublayer(thinkingDot)

        canvas.delegate = self
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.alwaysBounceVertical = true
        canvas.showsHorizontalScrollIndicator = false
        canvas.showsVerticalScrollIndicator = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.accessibilityIdentifier = "page"
        canvas.accessibilityLabel = "Diary page"
        addSubview(canvas)

        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            swipe.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
            swipe.delegate = self
            canvas.addGestureRecognizer(swipe)
            swipes.append(swipe)
        }
        skipTap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        skipTap.isEnabled = false
        canvas.addGestureRecognizer(skipTap)

        let spotter = PencilSpotter { [weak self] in self?.delegate?.canvasSawPencil() }
        canvas.addGestureRecognizer(spotter)

        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)

        for name in [NSNotification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange, .NSUndoManagerDidCloseUndoGroup] {
            NotificationCenter.default.addObserver(self, selector: #selector(undoChanged), name: name, object: undo)
        }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Appearance

    func apply(paper: DiaryPaper, ruling: DiaryRuling) {
        backgroundColor = paper.color
        replies.paper = paper.color
        rules.ruling = ruling
    }

    func apply(tool: PKTool, fingersWrite: Bool) {
        canvas.tool = tool
        canvas.drawingPolicy = fingersWrite ? .anyInput : .pencilOnly
        canvas.panGestureRecognizer.minimumNumberOfTouches = fingersWrite ? 2 : 1
        swipes.forEach { $0.numberOfTouchesRequired = fingersWrite ? 2 : 1 }
    }

    /// While the diary writes, the page is its own. A tap lets it finish at once.
    var diaryIsWriting = false {
        didSet {
            canvas.drawingGestureRecognizer.isEnabled = !diaryIsWriting
            skipTap.isEnabled = diaryIsWriting
        }
    }

    // MARK: Content

    func show(ink: PKDrawing, replies shown: [ReplyInkView.Reply]) {
        isLoading = true
        canvas.drawing = ink
        isLoading = false
        undo.removeAllActions()
        show(replies: shown)
        canvas.contentOffset = .zero
        align()
    }

    func show(replies shown: [ReplyInkView.Reply]) {
        replies.show(shown)
        accessibilityElements = [canvas] + replies.spokenReplies(in: self)
        updateContentHeight()
    }

    func advance(_ reply: UUID, to time: Double) { replies.advance(reply, to: time) }

    /// A drop of ink where the reply will begin, breathing while the diary thinks.
    func showThinking(at y: Double?, color: UIColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thinkingDot.isHidden = y == nil
        thinkingDot.removeAllAnimations()
        if let y {
            thinkingDot.backgroundColor = color.cgColor
            thinkingDot.position = CGPoint(x: Sheet.margin + 6, y: y + 26)
            let breath = CABasicAnimation(keyPath: "opacity")
            breath.fromValue = 0.12; breath.toValue = 0.7
            breath.duration = 1.1; breath.autoreverses = true; breath.repeatCount = .infinity
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            thinkingDot.add(breath, forKey: "breath")
        }
        CATransaction.commit()
    }

    /// Scrolls just enough to keep a stretch of the page in view.
    func reveal(from top: Double, to bottom: Double) {
        guard !canvas.isTracking, !canvas.isDecelerating else { return }
        let zoom = canvas.zoomScale, visible = canvas.bounds
        var y = visible.minY
        if bottom * zoom > visible.maxY - 90 { y = bottom * zoom - visible.height + 90 + 80 * zoom }
        if top * zoom < y + 40 { y = top * zoom - 40 }
        y = min(max(0, y), max(0, canvas.contentSize.height - visible.height))
        if abs(y - visible.minY) > 1 { canvas.setContentOffset(CGPoint(x: 0, y: y), animated: true) }
    }

    func forgetUndo() { undo.removeAllActions(); delegate?.canvasUndoStateDidChange() }
    var canUndo: Bool { undo.canUndo }
    var canRedo: Bool { undo.canRedo }
    func undoInk() { if undo.canUndo { undo.undo() } }
    func redoInk() { if undo.canRedo { undo.redo() } }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        grain.frame = bounds
        guard bounds.width > 0 else { return }
        if bounds.width != laidOutWidth || canvas.frame != bounds {
            // Keep the same place on the page through rotation and resizing.
            let place = canvas.zoomScale > 0 ? canvas.contentOffset.y / canvas.zoomScale : 0
            canvas.frame = bounds
            laidOutWidth = bounds.width
            let zoom = bounds.width / Sheet.width
            canvas.minimumZoomScale = zoom
            canvas.maximumZoomScale = zoom
            canvas.zoomScale = zoom
            updateContentHeight()
            canvas.contentOffset = CGPoint(x: 0, y: min(place * zoom, max(0, canvas.contentSize.height - bounds.height)))
            replies.inkScale = (window?.screen.scale ?? traitCollection.displayScale) * zoom
        }
        align()
    }

    private func updateContentHeight() {
        let zoom = canvas.zoomScale
        var bottom = Sheet.height
        if !canvas.drawing.strokes.isEmpty { bottom = max(bottom, canvas.drawing.bounds.maxY + 60) }
        let size = CGSize(width: bounds.width, height: max(bounds.height, bottom * zoom))
        if canvas.contentSize != size { canvas.contentSize = size }
        let paper = CGRect(x: 0, y: 0, width: Sheet.width, height: max(size.height / max(zoom, 0.01), Sheet.height))
        if rules.frame != paper {
            rules.frame = paper
            replies.frame = paper
        }
    }

    private func align() {
        let zoom = canvas.zoomScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sheet.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        sheet.layer.position = CGPoint(x: -canvas.contentOffset.x, y: -canvas.contentOffset.y)
        CATransaction.commit()
    }

    // MARK: Gestures

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) { delegate?.canvasWasSwiped(forward: swipe.direction == .left) }
    @objc private func tapped() { delegate?.canvasWasTapped() }
    @objc private func undoChanged() { delegate?.canvasUndoStateDidChange() }

    /// Fine, fixed paper grain. Barely visible; it only keeps the page from looking like a screen.
    private static let grainTile: UIImage = {
        let side = 256
        var generator = SystemRandomNumberGenerator()
        var pixels = [UInt8](repeating: 0, count: side * side)
        for i in pixels.indices { pixels[i] = UInt8.random(in: 90...255, using: &generator) }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider,
                            decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image, scale: 2, orientation: .up)
    }()
}

extension PageCanvas: PKCanvasViewDelegate {
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isLoading else { return }
        updateContentHeight()
        delegate?.canvasInkDidChange(canvasView.drawing)
    }
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { delegate?.canvasPenIsDown(true) }
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) { delegate?.canvasPenIsDown(false) }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { align() }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { align() }
}

extension PageCanvas: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

extension PageCanvas: UIPencilInteractionDelegate {
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        if UIPencilInteraction.preferredTapAction != .ignore { delegate?.canvasPencilWasTapped() }
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        if UIPencilInteraction.preferredTapAction != .ignore { delegate?.canvasPencilWasTapped() }
    }

    /// Apple Pencil Pro.
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended, UIPencilInteraction.preferredSqueezeAction != .ignore else { return }
        delegate?.canvasPencilWasTapped()
    }
}

/// Notices an Apple Pencil without taking part in what it does.
private final class PencilSpotter: UIGestureRecognizer {
    private let spotted: () -> Void
    init(_ spotted: @escaping () -> Void) {
        self.spotted = spotted
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if touches.contains(where: { $0.type == .pencil }) { spotted() }
        state = .failed
    }
}

private final class RulingView: UIView {
    var ruling = DiaryRuling.plain { didSet { if ruling != oldValue { setNeedsDisplay() } } }
    static let spacing = 46.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) { Self.draw(ruling, height: bounds.height) }

    static func draw(_ ruling: DiaryRuling, height: Double) {
        guard ruling != .plain else { return }
        UIColor(white: 0.35, alpha: ruling == .ruled ? 0.13 : 0.3).setFill()
        for y in stride(from: Sheet.top + spacing, to: height, by: spacing) {
            if ruling == .ruled {
                UIRectFillUsingBlendMode(CGRect(x: Sheet.margin / 2, y: y, width: Sheet.width - Sheet.margin, height: 0.7), .normal)
            } else {
                for x in stride(from: Sheet.margin, through: Sheet.width - Sheet.margin, by: spacing * 0.75) {
                    UIBezierPath(ovalIn: CGRect(x: x, y: y, width: 1.8, height: 1.8)).fill()
                }
            }
        }
    }
}

enum Ruling {
    @MainActor static func draw(_ ruling: DiaryRuling) { RulingView.draw(ruling, height: Sheet.height) }
}
