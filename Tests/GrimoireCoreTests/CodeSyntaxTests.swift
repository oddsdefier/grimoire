#if os(macOS)
import Foundation
import Testing
@testable import GrimoireCore

private func found(_ language: String, _ code: String) -> [String] {
    CodeSyntax(language: language).tokens(in: code).map {
        "\($0.token) \(code[$0.range].trimmingCharacters(in: .whitespaces))"
    }
}

@Test(arguments: [
    ("ts", "const a: Foo = go('if') // return", ["keyword const", "property a", "type Foo", "function go", "string 'if'", "comment // return"]),
    ("jsx", "<Card size={2}>https://a.b</Card>", ["keyword <Card", "property size", "number 2", "keyword </Card"]),
    ("ts", "Array<string>", ["type Array", "keyword string"]),
    ("css", ".tab:hover { color: #fff; margin: -2px }", ["type .tab", "type :hover", "property color", "number #fff", "property margin", "number -2px"]),
    ("bash", "npm run a --fix \"$X\" | jq # hi", ["function npm", "property --fix", "string \"$X\"", "function jq", "comment # hi"]),
    ("python", "def f(x): return None  # no", ["keyword def", "function f", "keyword return", "keyword None", "comment # no"]),
    ("html", "<a href=\"x\">if</a>", ["keyword <a", "property href", "string \"x\"", "keyword >", "keyword </a", "keyword >"]),
    ("json", "{\"a\": \"b\", \"c\": -1, \"d\": true}", ["property \"a\"", "string \"b\"", "property \"c\"", "number -1", "property \"d\"", "keyword true"]),
    ("yaml", "name: don't # x\non: true", ["property name", "comment # x", "property on", "keyword true"]),
    ("md", "# Hi\n- `a`", ["keyword # Hi", "number -", "string `a`"]),
    ("diff", "--- a\n+b\n-c\n d", ["comment --- a", "inserted +b", "deleted -c"]),
    ("swift", "let a = \"let\"", ["keyword let", "string \"let\""]),
    ("go", "func f() {}", ["keyword func", "function f"]),
])
func codeSyntaxFindsTokens(language: String, code: String, expected: [String]) {
    #expect(found(language, code) == expected)
}

@Test func codeSyntaxNamesTheLanguage() {
    #expect(CodeSyntax(language: "TSX title=\"a.tsx\"").label == "TSX")
    #expect(CodeSyntax(language: nil).label == "Code")
    #expect(CodeSyntax(language: "ruby").label == "ruby")
    #expect(found("ruby", "if 'a'").isEmpty)
    #expect(found("ts", "/* 🧙 open").count == 1)
}
#endif
