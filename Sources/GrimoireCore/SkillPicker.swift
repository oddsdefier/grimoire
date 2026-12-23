import Foundation

package struct SkillPicker {
    package enum Library {
        case spells([Skill])
        case ideas([Idea])
    }

    package struct Entry: Identifiable {
        package let id: String
        package let title: String
        package let markdown: String
        package var isPinned = false
    }

    package var query = "" {
        didSet { if query != oldValue { selectedID = nil } }
    }
    package var selectedID: String?

    private let descriptions = DescriptionCache()

    package init() {}

    /// Each word must be in the text of an idea, in any order.
    /// The selected idea always stays, so an edit never removes it from the list.
    ///
    /// For spells, each word must be in the name or the description.
    /// Names that start with the search come first, then other name matches, then description matches.
    /// Pinned skills lead each group.
    package func results(in library: Library, pins: Set<String> = []) -> [Entry] {
        var entries: [Entry]
        let words = query.split(whereSeparator: \.isWhitespace)
        switch library {
        case .spells(let skills):
            entries = skills.map { Entry(id: $0.id, title: $0.id, markdown: $0.markdown) }
        case .ideas(let ideas):
            return ideas.filter { idea in
                idea.id == selectedID || words.allSatisfy { idea.text.localizedCaseInsensitiveContains($0) }
            }.map { Entry(id: $0.id, title: $0.title, markdown: $0.text) }
        }
        if !pins.isEmpty {
            for index in entries.indices { entries[index].isPinned = pins.contains(entries[index].id) }
            entries = entries.filter(\.isPinned) + entries.filter { !$0.isPinned }
        }
        guard !words.isEmpty else { return entries }
        let start = Self.spaced(words.joined(separator: " "))
        var leading: [Entry] = []
        var named: [Entry] = []
        var described: [Entry] = []
        for entry in entries {
            let missing = words.filter { !entry.title.localizedCaseInsensitiveContains($0) }
            if Self.spaced(entry.title).range(of: start, options: [.anchored, .caseInsensitive], locale: .current) != nil {
                leading.append(entry)
            } else if missing.isEmpty {
                named.append(entry)
            } else if let description = descriptions.description(of: entry),
                      missing.allSatisfy({ description.localizedCaseInsensitiveContains($0) }) {
                described.append(entry)
            }
        }
        return leading + named + described
    }

    /// A search for "ui polish" must also find the start of "ui-polish".
    private static func spaced(_ text: String) -> String {
        text.replacingOccurrences(of: "-", with: " ")
    }

    package func preview(in results: [Entry]) -> Entry? {
        guard let selectedID else { return results.first }
        return results.first { $0.id == selectedID } ?? results.first
    }

    package mutating func selectFirst(in results: [Entry]) {
        selectedID = results.first?.id
    }

    package mutating func selectLast(in results: [Entry]) {
        selectedID = results.last?.id
    }

    package enum Direction { case up, down }

    /// Moves from the previewed skill, which is the first one when nothing is selected.
    package mutating func move(_ direction: Direction, in results: [Entry]) {
        guard !results.isEmpty else { return selectedID = nil }
        let index = results.firstIndex { $0.id == selectedID } ?? 0
        selectedID = results[min(max(index + (direction == .down ? 1 : -1), 0), results.count - 1)].id
    }
}

/// Results are read on every redraw, so each description is parsed once per version of a skill.
private final class DescriptionCache {
    private var parsed: [String: (markdown: String, description: String?)] = [:]

    func description(of entry: SkillPicker.Entry) -> String? {
        if let hit = parsed[entry.id], hit.markdown == entry.markdown { return hit.description }
        let description = FrontMatter.description(in: entry.markdown)
        parsed[entry.id] = (entry.markdown, description)
        return description
    }
}
