import Foundation

/// The metadata block at the top of a skill file.
package struct FrontMatter {
    package struct Field {
        package let name: String
        package let value: String
    }

    /// The top-level fields that have a value, in source order.
    package let fields: [Field]

    package var description: String? { value(of: "description") }

    /// The agent never starts this skill by itself. A person must call it by name.
    package var isManualOnly: Bool { value(of: "disable-model-invocation")?.lowercased() == "true" }

    /// Skills put the author at the top level or inside `metadata`.
    package var author: String? {
        let nested = value(of: "metadata").map {
            Self.parseFields($0.split(whereSeparator: \.isNewline)[...])
        }
        let author = value(of: "author") ?? nested?.first { $0.name == "author" }?.value
        // A nested author has no single name to show.
        return author?.contains(where: \.isNewline) == true ? nil : author
    }

    private func value(of name: String) -> String? { fields.first { $0.name == name }?.value }

    package static func split(_ source: String) -> (header: FrontMatter, body: String) {
        guard let (lines, rest) = scan(source) else { return (FrontMatter(fields: []), source) }
        let body = rest.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\n")
        return (FrontMatter(fields: parseFields(lines[...])), body)
    }

    /// Reads only the metadata block, so search never scans the skill text.
    package static func description(in source: String) -> String? {
        guard let (lines, _) = scan(source) else { return nil }
        return FrontMatter(fields: parseFields(lines[...])).description
    }

    private static func scan(_ source: String) -> (lines: [Substring], rest: Substring)? {
        guard source.hasPrefix("---") else { return nil }
        var rest = source[...]
        func nextLine() -> Substring? {
            guard let end = rest.firstIndex(where: \.isNewline) else { return nil }
            defer { rest = rest[rest.index(after: end)...] }
            return rest[..<end]
        }
        guard nextLine() == "---" else { return nil }
        var lines: [Substring] = []
        while true {
            let next = nextLine()
            let line = next ?? rest
            if line == "---" || line == "..." {
                if next == nil { rest = "" }
                break
            }
            guard next != nil else { return nil }
            lines.append(line)
        }
        guard let first = lines.first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
              first.firstMatch(of: /^[A-Za-z_][A-Za-z0-9_-]*:/) != nil else { return nil }
        return (lines, rest)
    }

    /// Reads enough YAML to show it: quoted and folded text become one line, and nested values keep their lines.
    private static func parseFields(_ lines: ArraySlice<Substring>) -> [Field] {
        var groups: [(name: String, first: String, rest: [Substring])] = []
        for line in lines {
            if let match = line.wholeMatch(of: /([A-Za-z_][A-Za-z0-9_-]*):(?:\s+(.*))?/) {
                groups.append((String(match.1), (match.2 ?? "").trimmingCharacters(in: .whitespaces), []))
            } else if !groups.isEmpty, !line.hasPrefix("#") {
                groups[groups.count - 1].rest.append(line)
            }
        }
        return groups.compactMap { group in
            let isBlock = group.first.wholeMatch(of: /[>|][+-]?/) != nil
            let value: String
            if group.first.isEmpty || group.first.hasPrefix("|") && isBlock {
                let indent = group.rest.filter { !$0.allSatisfy(\.isWhitespace) }
                    .map { $0.prefix(while: \.isWhitespace).count }.min() ?? 0
                value = group.rest.map { $0.dropFirst(indent) }.joined(separator: "\n")
            } else {
                let parts = (isBlock ? [] : [group.first]) + group.rest.map { $0.trimmingCharacters(in: .whitespaces) }
                value = unquote(parts.filter { !$0.isEmpty }.joined(separator: " "))
            }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : Field(name: group.name, value: trimmed)
        }
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2, let quote = value.first, quote == value.last else { return value }
        let inner = String(value.dropFirst().dropLast())
        switch quote {
        case "\"": return inner.replacing("\\\"", with: "\"")
        case "'": return inner.replacing("''", with: "'")
        default: return value
        }
    }
}
