import UIKit

// [block-copy] Jon (2026-12-15, a drafted text message in a reply's quote he couldn't copy): a tap on a quote copies
// the quote's words, as a tap on a code card copies its code (Telegram's tap-to-copy on monospace). What goes on the
// clipboard is what a person would paste into a message: the words as drawn, no `>` marks, a list's numbers and
// bullets kept (one space after them, not the drawing's tab), a link as its address, none of the drawing's own marks
// (word joiners, the desktop look's curly quote marks round a quote, attachment stand-ins). A tap on a link in the
// quote still opens the link (ChatBubbleCell.tapped asks for links first). Quotes and code cards both show a small
// Copy glyph in their corner.

nonisolated enum BlockCopy {
    /// The room a quote's words keep clear at their trailing end for its Copy glyph.
    static var quoteRoom: CGFloat { dp(24) }

    /// A quote's (or any drawn block's) words as plain text for the clipboard.
    /// `drawnMarks`: the quote was drawn between the desktop look's curly marks (`ThemeTable.portalDesktop`).
    static func plain(_ text: NSAttributedString, drawnMarks: Bool = false) -> String {
        let out = NSMutableString()
        let ns = text.string as NSString
        text.enumerateAttribute(.chatLink, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            let words = ns.substring(with: range)
            if let url = value as? URL, let address = address(url, words: words) {
                out.append(address)
            } else {
                out.append(words)
            }
        }
        return clean(out as String, drawnMarks: drawnMarks)
    }

    /// A link as its address. A mail or phone link whose words are already the address (or a link drawn as its own
    /// address) keeps its words.
    static func address(_ url: URL, words: String) -> String? {
        let shown = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = url.absoluteString
        if shown == full { return nil }
        if let scheme = url.scheme?.lowercased(), scheme == "mailto" || scheme == "tel" || scheme == "sms" {
            let bare = String(full.dropFirst(scheme.count + 1))
            return shown == bare.removingPercentEncoding || shown == bare ? nil : bare.removingPercentEncoding ?? bare
        }
        // An address drawn without its scheme ("example.com/x") is the address already.
        if let host = url.host, shown.hasPrefix(host) || shown.hasPrefix("www.") && shown.contains(host) { return nil }
        // An in-app link (a file path, an attachment): its words are what reads.
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return full
    }

    /// The drawing's own marks out, a list marker's tab as a space, the edges trimmed.
    static func clean(_ text: String, drawnMarks: Bool = false) -> String {
        var s = text
        for mark in ["\u{FFFC}", "\u{2060}", "\u{200B}", "\u{FEFF}", "\u{00AD}"] { s = s.replacingOccurrences(of: mark, with: "") }
        // A drawn paragraph ends in "\n" (its spacing is the drawing's): pasted, paragraphs keep a blank line between
        // them, a list's items stay one per line. A soft break (U+2028) is a plain line break.
        s = paragraphs(s)
        s = s.replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\t", with: " ")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // [portal] The desktop look draws a quote between curly marks that aren't in the message.
        if drawnMarks, s.hasPrefix(PortalTranscript.quoteOpen), s.hasSuffix(PortalTranscript.quoteClose), s.count >= 2 {
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Trailing spaces on each line (a hard break's) go.
        return s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                var line = Substring(line)
                while line.last == " " { line = line.dropLast() }
                return String(line)
            }
            .joined(separator: "\n")
    }

    /// A list line as drawn: its bullet or number, then a tab (`MarkdownRenderer`'s list).
    static func isListLine(_ line: Substring) -> Bool {
        var rest = line.drop { $0 == " " || $0 == "\t" }
        guard let first = rest.first else { return false }
        // A bullet (with or without its text-style selector, one Character either way).
        if let scalar = first.unicodeScalars.first, "•◦▪".unicodeScalars.contains(scalar) {
            return rest.dropFirst().first == "\t"
        }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return false }
        rest = rest.dropFirst(digits.count)
        guard rest.first == "." || rest.first == ")" else { return false }
        return rest.dropFirst().first == "\t"
    }

    /// Paragraph ends ("\n") as a blank line, except between two of a list's items.
    static func paragraphs(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > 1 else { return text }
        var out = String(lines[0])
        for i in 1..<lines.count {
            let tight = lines[i].isEmpty || lines[i - 1].isEmpty || (isListLine(lines[i]) && isListLine(lines[i - 1]))
            out += (tight ? "\n" : "\n\n") + lines[i]
        }
        return out
    }
}
