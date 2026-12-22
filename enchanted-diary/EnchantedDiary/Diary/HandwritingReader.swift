import DiaryCore
import PencilKit
import UIKit
import Vision

/// Reads handwriting on the iPad with Apple's Vision framework.
@MainActor
enum HandwritingReader {
    struct Failure: Error {}

    static func read(_ ink: PKDrawing) async throws -> Reading {
        guard !ink.strokes.isEmpty, let image = image(of: ink, longestSide: 4000, scale: 3)?.cgImage else {
            return Reading(text: "", verdict: .illegible)
        }
        let lines = try await recognize(image)
        // Where the ink is, in the image's coordinates.
        let bounds = area(of: ink), scale = Double(image.width) / bounds.width
        let points = ink.strokes.flatMap { stroke -> [(x: Double, y: Double)] in
            // An erased part is still in the path, but no longer inside the mask.
            let left = stroke.mask == nil ? Array(stroke.path.interpolatedPoints(by: .distance(6)))
                : stroke.maskedPathRanges.flatMap { Array(stroke.path.interpolatedPoints(in: $0, by: .distance(6))) }
            return left.map { point -> (x: Double, y: Double) in
                let place = point.location.applying(stroke.transform)
                return (x: (place.x - bounds.minX) * scale, y: (place.y - bounds.minY) * scale)
            }
        }
        let checker = UITextChecker()
        let languages = checkerLanguages()
        var reading = ReadingJudge.judge(lines, inkRead: ReadingJudge.inkRead(points, in: lines)) { word in
            let range = NSRange(location: 0, length: word.utf16.count)
            return languages.contains {
                checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: $0).location == NSNotFound
            }
        }
        // Vision can invent a fluent sentence and be sure of it. Show it the same ink at another size before believing it.
        if reading.verdict == .clear, let smaller = self.image(of: ink, longestSide: 2400, scale: 1.7)?.cgImage {
            let again = ReadingJudge.judge(try await recognize(smaller)) { _ in true }
            if ReadingJudge.agreement(reading.text, again.text) < 0.7 { reading.verdict = .doubtful }
        }
        return reading
    }

    private static func checkerLanguages() -> [String] {
        let available = UITextChecker.availableLanguages
        let wanted = Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier } + ["en"]
        return available.filter { language in wanted.contains { language.hasPrefix($0) } }
    }

    private static func area(of ink: PKDrawing) -> CGRect { ink.bounds.insetBy(dx: -36, dy: -36) }

    /// Black ink on white, whatever the writer chose, because that is what recognition reads best.
    static func image(of ink: PKDrawing, longestSide: Double, scale: Double) -> UIImage? {
        let plain = PKDrawing(strokes: ink.strokes.map { stroke in
            var stroke = stroke
            stroke.ink = PKInk(stroke.ink.inkType, color: .black)
            return stroke
        })
        let bounds = area(of: ink)
        guard !bounds.isEmpty, !bounds.isInfinite else { return nil }
        let scale = min(scale, longestSide / max(bounds.width, bounds.height))
        var strokes = UIImage()
        // PencilKit lightens dark ink when it thinks the interface is dark.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            strokes = plain.image(from: bounds, scale: scale)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: bounds.size))
            strokes.draw(in: CGRect(origin: .zero, size: bounds.size))
        }
    }

    private nonisolated static func recognize(_ image: CGImage) async throws -> [RecognizedLine] {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let supported = (try? request.supportedRecognitionLanguages()) ?? []
            let preferred = Locale.preferredLanguages.compactMap { wanted in
                supported.first { $0 == wanted }
                    ?? supported.first { $0.prefix(2) == wanted.prefix(2) }
            }
            var languages: [String] = []
            for language in preferred + ["en-US"] where !languages.contains(language) { languages.append(language) }
            request.recognitionLanguages = languages
            request.automaticallyDetectsLanguage = languages.count > 1
            try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
            return (request.results ?? []).compactMap { observation in
                guard let best = observation.topCandidates(1).first else { return nil }
                // Vision measures from the bottom left, in fractions of the image.
                let box = observation.boundingBox, width = Double(image.width), height = Double(image.height)
                return RecognizedLine(text: best.string, confidence: Double(best.confidence),
                                      x: box.minX * width, y: (1 - box.maxY) * height,
                                      width: box.width * width, height: box.height * height)
            }
        }.value
    }
}
