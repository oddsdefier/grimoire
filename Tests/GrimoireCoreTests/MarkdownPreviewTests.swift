#if os(macOS)
import Foundation
import Testing
@testable import GrimoireCore

@Test func skillPreviewRendersMarkdownBlocks() throws {
    let document = MarkdownPreviewDocument("""
    ---
    name: sample
    description: Example skill
    ---

    # Use **this skill**

    3. First
       - Nested
    4. Next

    > A note

    ```sh
    printf '*literal*'
    ```

    | Name | Value |
    | --- | --- |
    | Mode | Ready |
    """)

    #expect(document.header.fields.map { "\($0.name)=\($0.value)" } == ["name=sample", "description=Example skill"])
    try #require(document.blocks.count == 7)
    let heading = document.blocks[0]
    guard case .heading(1) = heading.kind else {
        Issue.record("Expected a level-one heading")
        return
    }
    let bold = try #require(heading.text.range(of: "this skill"))
    #expect(heading.text[bold].inlinePresentationIntent == .stronglyEmphasized)
    #expect(document.blocks[1...3].map(\.marker) == ["3.", "•", "4."])
    #expect(document.blocks[1...3].map(\.listDepth) == [1, 2, 1])
    #expect(document.blocks[4].quoteDepth == 1)
    guard case .code(language: "sh") = document.blocks[5].kind,
          case .table(let rows) = document.blocks[6].kind else {
        Issue.record("Expected a code block followed by a table")
        return
    }
    #expect(String(document.blocks[5].text.characters) == "printf '*literal*'\n")
    #expect(rows.map { $0.map { String($0.characters) } } == [["Name", "Value"], ["Mode", "Ready"]])
}

@Test func skillPreviewReadsMetadataFields() {
    let document = MarkdownPreviewDocument("""
    ---
    # A comment
    name: 'it''s'
    description: >-
      Folded text
      on two lines: yes
    argument-hint: "say \\"hi\\""
    empty:
    paths:
      - a
      - b
    note: |
      one
        two
    ---
    Body
    """)

    #expect(document.header.fields.map(\.name) == ["name", "description", "argument-hint", "paths", "note"])
    #expect(document.header.fields.map(\.value) == [
        "it's", "Folded text on two lines: yes", "say \"hi\"", "- a\n- b", "one\n  two",
    ])
    #expect(MarkdownPreviewDocument("Body").header.fields.isEmpty)
}

@Test func skillPreviewKeepsWebLinksAndTreatsOtherContentAsText() throws {
    let document = MarkdownPreviewDocument("""
    [Web](https://example.com), [local](file:///tmp/skill), and ![diagram](https://example.com/image.png).

    <div>Literal HTML</div>
    """)

    let paragraph = try #require(document.blocks.first?.text)
    let web = try #require(paragraph.range(of: "Web"))
    let local = try #require(paragraph.range(of: "local"))
    let diagram = try #require(paragraph.range(of: "diagram"))
    #expect(paragraph[web].link?.absoluteString == "https://example.com")
    #expect(paragraph[local].link == nil)
    #expect(paragraph[diagram].imageURL == nil)
    #expect(document.blocks.contains { String($0.text.characters).contains("<div>Literal HTML</div>") })
}

@Test func skillPreviewLinksBareWebAddresses() throws {
    let document = MarkdownPreviewDocument("""
    See https://example.com/a_b?c=1. Read SKILL.md, `https://code.example`, or [https://shown.example](https://real.example).

    Next https://second.example

    Last

    ```
    https://block.example
    ```

    | Site |
    | --- |
    | https://table.example |
    """)

    func links(_ text: AttributedString) -> [String] {
        text.runs[\.link].compactMap { link, range in link.map { "\(String(text[range].characters)) \($0)" } }
    }
    try #require(document.blocks.count == 5)
    #expect(links(document.blocks[0].text) == [
        "https://example.com/a_b?c=1 https://example.com/a_b?c=1", "https://shown.example https://real.example",
    ])
    #expect(links(document.blocks[1].text) == ["https://second.example https://second.example"])
    #expect(links(document.blocks[3].text).isEmpty)
    guard case .table(let rows) = document.blocks[4].kind else {
        Issue.record("Expected a table")
        return
    }
    #expect(rows.flatMap { $0 }.flatMap(links) == ["https://table.example https://table.example"])
}

@Test(arguments: [
    ("author: Emil", "Emil"),
    ("metadata:\n  version: 2\n  author: \"Emil K\"", "Emil K"),
    ("author: Top\nmetadata:\n  author: Nested", "Top"),
    ("author:\n  name: Emil\n  url: x", nil),
    ("name: sample", nil),
] as [(String, String?)])
func skillHeaderReadsTheAuthor(fields: String, expected: String?) {
    #expect(FrontMatter.split("---\n\(fields)\n---\nBody").header.author == expected)
}

@Test func skillHeaderMarksManualOnlySkills() {
    func manual(_ field: String) -> Bool { FrontMatter.split("---\nname: a\n\(field)\n---\n").header.isManualOnly }
    #expect(manual("disable-model-invocation: true"))
    #expect(!manual("disable-model-invocation: false"))
    #expect(!manual("description: disable-model-invocation: true"))
    #expect(!FrontMatter.split("disable-model-invocation: true").header.isManualOnly)
}
#endif
