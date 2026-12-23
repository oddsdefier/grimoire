import Foundation

/// Turns selected spell text into plain text for the clipboard.
package enum SelectionText {
    /// Holds the text to copy in place of the characters on screen, such as a list marker or a code block.
    package static let replacement = NSAttributedString.Key("GrimoireReplacement")

    package static func plain(_ text: NSAttributedString, in range: NSRange) -> String {
        var result = ""
        text.enumerateAttribute(replacement, in: range) { value, range, _ in
            result += value as? String ?? (text.string as NSString).substring(with: range)
        }
        // A line separator breaks a line inside a paragraph. Other apps expect a newline.
        result = result.replacingOccurrences(of: "\u{2028}", with: "\n")
        // A triple-click also selects the paragraph end.
        while result.last?.isNewline == true { result.removeLast() }
        return result
    }
}
