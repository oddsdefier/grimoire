#if os(macOS)
import Foundation

/// Finds the coloured parts of a code sample. An unknown language gives a label but no tokens.
package struct CodeSyntax {
    package enum Token {
        case comment, string, number, keyword, type, function, property, inserted, deleted
    }

    package let label: String
    private let grammar: Grammar?

    /// `language` is the text after a Markdown code fence. Only its first word counts.
    package init(language: String?) {
        let name = language?.lowercased().prefix { $0.isLetter || $0.isNumber || "+-#".contains($0) } ?? ""
        switch name {
        case "": (label, grammar) = ("Code", nil)
        case "js", "javascript", "mjs", "cjs": (label, grammar) = ("JavaScript", .script)
        case "jsx": (label, grammar) = ("JSX", .script)
        case "ts", "typescript": (label, grammar) = ("TypeScript", .script)
        case "tsx": (label, grammar) = ("TSX", .script)
        case "swift": (label, grammar) = ("Swift", .swift)
        case "go", "golang": (label, grammar) = ("Go", .go)
        case "python", "py": (label, grammar) = ("Python", .python)
        case "bash", "sh", "shell", "zsh", "console": (label, grammar) = ("Shell", .shell)
        case "css", "scss": (label, grammar) = (name.uppercased(), .css)
        case "html", "svg", "xml": (label, grammar) = (name.uppercased(), .markup)
        case "json", "jsonc": (label, grammar) = ("JSON", .json)
        case "yaml", "yml": (label, grammar) = ("YAML", .yaml)
        case "markdown", "md": (label, grammar) = ("Markdown", .markdown)
        case "diff", "patch": (label, grammar) = ("Diff", .diff)
        case "text", "txt", "plaintext": (label, grammar) = ("Text", nil)
        default: (label, grammar) = (String(name), nil)
        }
    }

    /// Tokens come in source order and do not overlap.
    package func tokens(in code: String) -> [(token: Token, range: Range<String.Index>)] {
        guard let grammar else { return [] }
        let whole = NSRange(code.startIndex..., in: code)
        return grammar.regex.matches(in: code, range: whole).compactMap { match in
            for (index, token) in grammar.tokens.enumerated() {
                if let range = Range(match.range(at: index + 1), in: code) { return (token, range) }
            }
            return nil
        }
    }
}

/// One pass over the source with the rules in priority order, so a keyword inside a string stays a string.
/// Each rule becomes one capture group. Rules must not add capture groups of their own.
private struct Grammar: Sendable {
    let regex: NSRegularExpression
    let tokens: [CodeSyntax.Token]

    init(_ rules: [(CodeSyntax.Token, String)]) {
        tokens = rules.map(\.0)
        let pattern = rules.map { "(\($0.1))" }.joined(separator: "|")
        // The patterns are constants, and the tests load each grammar.
        regex = try! NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
    }

    private static let slashComment = #"(?<!:)//[^\n]*|/\*[\s\S]*?(?:\*/|\z)"#
    private static let quoted = #""(?:\\.|[^"\\\n])*+"|'(?:\\.|[^'\\\n])*+'"#
    private static let number = #"\b(?:0[xX][\da-fA-F_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?)\b"#
    private static let typeName = #"\b[A-Z]\w*"#
    private static let call = #"\b[A-Za-z_]\w*(?=\()"#

    private static func words(_ list: String) -> String {
        "(?<![.\\w$-])(?:\(list.replacing(" ", with: "|")))(?![\\w$-])"
    }

    static let script = Grammar([
        (.comment, slashComment),
        (.string, quoted + #"|`(?:\\[\s\S]|[^`\\])*+`"#),
        (.keyword, #"(?<![\w)])<[A-Za-z][\w.]*(?=[\s/>])|</[A-Za-z][\w.]*"#),
        (.property, #"(?<![\w$.-])(?!default\b)[A-Za-z_$][\w$]*(?=\??:(?![:/]))|\b[A-Za-z][\w-]*(?==["'{])"#),
        (.keyword, words("""
            abstract any as async await boolean break case catch class const continue declare default delete do else \
            enum export extends false finally for from function if implements import in infer instanceof interface \
            keyof let never new null number of private protected public readonly return satisfies static string super \
            switch this throw true try type typeof undefined unknown var void while yield
            """)),
        (.number, number), (.function, call), (.type, typeName),
    ])

    static let swift = Grammar([
        (.comment, slashComment),
        (.string, #""""[\s\S]*?(?:"""|\z)|"(?:\\.|[^"\\\n])*+""#),
        (.keyword, #"[@#][A-Za-z]\w*"#),
        (.keyword, words("""
            actor any as associatedtype async await break case catch class continue default defer do else enum \
            extension false fileprivate final for func guard if import in init inout internal is let mutating nil \
            open override package private protocol public repeat rethrows return self Self some static struct \
            subscript super switch throw throws true try typealias var weak where while
            """)),
        (.number, number), (.function, call), (.type, typeName),
    ])

    static let go = Grammar([
        (.comment, slashComment), (.string, quoted + "|`[^`]*`"),
        (.keyword, words("""
            any bool break byte case chan const continue default defer else error fallthrough false for func go goto \
            if import int int64 interface map nil package range return rune select string struct switch true type var
            """)),
        (.number, number), (.function, call), (.type, typeName),
    ])

    static let python = Grammar([
        (.comment, #"#[^\n]*"#),
        (.string, #"\b[rbfuRBFU]{0,2}(?:"""[\s\S]*?(?:"""|\z)|'''[\s\S]*?(?:'''|\z))|"""[\s\S]*?(?:"""|\z)|'''[\s\S]*?(?:'''|\z)|"#
            + #"\b[rbfuRBFU]{1,2}(?:"# + quoted + ")|" + quoted),
        (.keyword, #"^[ \t]*@[\w.]+"#),
        (.keyword, words("""
            False None True and as assert async await break class continue def del elif else except finally for from \
            global if import in is lambda nonlocal not or pass raise return self try while with yield
            """)),
        (.number, number), (.function, call), (.type, typeName),
    ])

    static let shell = Grammar([
        (.comment, #"(?<![^\s;(])#[^\n]*"#),
        (.string, #""(?:\\[\s\S]|[^"\\])*+"|'[^']*'"#),
        (.type, #"\$(?:\{[^}\n]*\}|\w+|[@#?*!$-])"#),
        (.property, #"(?<![^\s;(])[A-Za-z_]\w*(?==)|(?<=\s)--?[A-Za-z][\w-]*"#),
        (.keyword, words("case do done elif else esac export fi for function if in local return then until while")),
        (.function, #"(?:^[ \t]*(?:\$[ \t]+)?|(?<=[|;&(])[ \t]*)[A-Za-z_][\w.+-]*(?![\w=/])"#),
        (.number, #"(?<![\w./-])\d+(?![\w./-])"#),
    ])

    static let css = Grammar([
        (.comment, #"/\*[\s\S]*?(?:\*/|\z)|(?<=^|\s)//[^\n]*"#),
        (.string, quoted),
        (.keyword, #"@[\w-]+|![a-z]+"#),
        (.property, #"(?<![\w.#:-])-{0,2}[A-Za-z][\w-]*(?=\s*:[^{};]*(?:[;}]|\z))|--[\w-]+"#),
        (.number, #"#[\da-fA-F]{3,8}\b|(?<![\w-])-?(?:\d+\.?\d*|\.\d+)(?:%|[a-z]+)?"#),
        (.function, #"[A-Za-z][\w-]*(?=\()"#),
        (.type, #"[.#][A-Za-z_][\w-]*|::?[a-z][\w-]*(?=[^;{}]*\{)"#),
    ])

    static let markup = Grammar([
        (.comment, #"<!--[\s\S]*?(?:-->|\z)"#),
        (.keyword, #"</?[A-Za-z!][\w:.-]*|/?>"#),
        (.string, #"(?<==)(?:"[^"]*"|'[^']*')"#),
        (.property, #"(?<=\s)[@:A-Za-z][\w:.-]*(?==)"#),
        (.number, #"&#?\w+;"#),
    ])

    static let json = Grammar([
        (.comment, slashComment),
        (.property, #""(?:\\.|[^"\\\n])*+"(?=\s*:)"#),
        (.string, #""(?:\\.|[^"\\\n])*+""#),
        (.keyword, #"\b(?:true|false|null)\b"#),
        (.number, #"-?"# + number),
    ])

    static let yaml = Grammar([
        (.comment, #"(?<!\S)#[^\n]*"#),
        (.property, #"^[ \t]*(?:- +)?["']?[\w./-]+["']?(?=:(?:\s|$))"#),
        (.string, #"(?<=[:\[,-]\s|\[)(?:"(?:\\.|[^"\\])*+"|'[^']*')"#),
        (.keyword, #"(?<=[:-]\s)(?:true|false|null|yes|no)(?=\s*$)"#),
        (.number, #"(?<=[:-]\s)-?\d+(?:\.\d+)?(?=\s*$)"#),
    ])

    static let markdown = Grammar([
        (.comment, #"<!--[\s\S]*?(?:-->|\z)|^[ \t]*>[^\n]*"#),
        (.string, #"^[ \t]*(?:`{3,}|~{3,})[^\n]*|`[^`\n]+`"#),
        (.keyword, #"^#{1,6} [^\n]*|^---$"#),
        (.number, #"^[ \t]*(?:[-*+]|\d+\.)(?= )"#),
        (.type, #"\*\*[^*\n]+\*\*"#),
        (.function, #"!?\[[^\]\n]*\]\([^)\n]*\)"#),
        (.property, #"^[\w-]+(?=: )"#),
    ])

    static let diff = Grammar([
        (.comment, #"^(?:diff |index |--- |\+\+\+ )[^\n]*"#),
        (.keyword, #"^@@[^\n]*"#),
        (.inserted, #"^\+[^\n]*"#),
        (.deleted, #"^-[^\n]*"#),
    ])
}
#endif
