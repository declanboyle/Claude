import Foundation

/// Prepares model output for a pen that knows only the characters in a `PenHand`.
public enum WritableText {
    private static let substitutions: [Character: String] = [
        "œ": "oe", "Œ": "OE", "‐": "-", "‑": "-", "‒": "–", "―": "—", "−": "-", "\u{00A0}": " ",
        "„": "“", "‟": "“", "‚": "‘", "‛": "‘", "′": "'", "″": "\"", "•": "-", "→": "-", "×": "x",
    ]

    /// Splits text into paragraphs of words that `hand` can write. Works word by
    /// word, so preparing a prefix of a text gives a prefix of the result.
    public static func paragraphs(_ text: String, for hand: PenHand) -> [[String]] {
        text.split(whereSeparator: \.isNewline)
            .map { line in
                var words = line.split(whereSeparator: \.isWhitespace).map(String.init)
                // Markdown should never arrive, but a stray heading or bullet must not be inked.
                if let first = words.first, words.count > 1, !first.isEmpty,
                   first.allSatisfy({ $0 == "#" }) || ["*", "-", "•", ">"].contains(first) {
                    words.removeFirst()
                }
                return words.compactMap { word in
                    let written = write(word, with: hand)
                    return written.isEmpty ? nil : written
                }
            }
            .filter { !$0.isEmpty }
    }

    private static func write(_ word: String, with hand: PenHand) -> String {
        var out = ""
        for character in word where character != "*" && character != "`" {
            if hand.canWrite(character) {
                out.append(character)
            } else if let substitute = substitutions[character] {
                out += substitute
            } else {
                // Strip an unknown accent, or romanise another script, before giving up on a letter.
                let plain = String(character).applyingTransform(.toLatin, reverse: false)?
                    .applyingTransform(.stripDiacritics, reverse: false) ?? ""
                out += plain.filter { hand.canWrite($0) && !$0.isWhitespace }
            }
        }
        return out
    }

    /// While text is still arriving, the last word may be incomplete. Returns the part that is certain.
    public static func settledPrefix(of text: String) -> String {
        guard let end = text.lastIndex(where: \.isWhitespace) else { return "" }
        return String(text[..<end])
    }
}
