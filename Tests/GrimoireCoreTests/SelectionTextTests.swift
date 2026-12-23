import Foundation
import Testing
@testable import GrimoireCore

@Suite struct SelectionTextTests {
    private func piece(_ text: String, copies replacement: String? = nil) -> NSAttributedString {
        NSAttributedString(string: text, attributes: replacement.map { [SelectionText.replacement: $0] } ?? [:])
    }

    private func joined(_ pieces: NSAttributedString...) -> NSAttributedString {
        let result = NSMutableAttributedString()
        pieces.forEach(result.append)
        return result
    }

    @Test func paragraphsListsAndCodeCopyAsPlainText() {
        let text = joined(piece("First"), piece("\n", copies: "\n\n"), piece("\t•\t", copies: "- "), piece("Item"),
                          piece("\n", copies: "\n\n"), piece("\u{fffc}", copies: "swift build"))
        #expect(SelectionText.plain(text, in: NSRange(location: 0, length: text.length))
            == "First\n\n- Item\n\nswift build")
    }

    @Test func aPartialSelectionCopiesOnlyThatPart() {
        let text = joined(piece("First"), piece("\n", copies: "\n\n"), piece("Second"))
        #expect(SelectionText.plain(text, in: NSRange(location: 3, length: 6)) == "st\n\nSec")
    }

    @Test func theParagraphEndIsNotCopied() {
        let text = joined(piece("One\u{2028}Two"), piece("\n", copies: "\n\n"))
        #expect(SelectionText.plain(text, in: NSRange(location: 0, length: text.length)) == "One\nTwo")
    }
}
