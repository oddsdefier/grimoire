import Foundation

package struct SkillPicker {
    package enum Library {
        case local([LocalSkill])
        case remote([Skill])
    }

    package struct Entry: Identifiable {
        package let id: String
        package let title: String
        package let markdown: String
        package var local: LocalSkill?
    }

    package var query = "" {
        didSet { if query != oldValue { selectedID = nil } }
    }
    package var stage: LocalSkill.Stage? {
        didSet { if stage != oldValue { selectedID = nil } }
    }
    package var selectedID: String?

    private let descriptions = DescriptionCache()

    package init() {}

    /// Skills whose name matches come first, then skills whose description matches.
    package func results(in library: Library) -> [Entry] {
        let entries: [Entry]
        switch library {
        case .remote(let skills):
            entries = skills.map { Entry(id: $0.id, title: $0.id, markdown: $0.markdown) }
        case .local(let skills):
            entries = skills.filter { stage == nil || $0.stage == stage }
                .map { Entry(id: $0.id.uuidString, title: $0.name, markdown: $0.markdown, local: $0) }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return entries }
        var named: [Entry] = []
        var described: [Entry] = []
        for entry in entries {
            if entry.title.localizedCaseInsensitiveContains(needle) {
                named.append(entry)
            } else if descriptions.description(of: entry)?.localizedCaseInsensitiveContains(needle) == true {
                described.append(entry)
            }
        }
        return named + described
    }

    package func preview(in results: [Entry]) -> Entry? {
        guard let selectedID else { return results.first }
        return results.first { $0.id == selectedID } ?? results.first
    }

    package mutating func selectFirst(in results: [Entry]) {
        selectedID = results.first?.id
    }

    package enum Direction { case up, down }

    package mutating func move(_ direction: Direction, in results: [Entry]) {
        guard let index = results.firstIndex(where: { $0.id == selectedID }) else {
            selectFirst(in: results)
            return
        }
        let next = index + (direction == .down ? 1 : -1)
        if results.indices.contains(next) { selectedID = results[next].id }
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
