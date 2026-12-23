import Foundation
import Testing
@testable import GrimoireCore

@MainActor
struct SkillFolderTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var root: URL { base.appending(path: "skills") }

    private func write(_ text: String, to path: String) throws {
        let file = base.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file, options: .atomic)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition())
    }

    @Test func readsSkillFoldersAndLinksInNameOrder() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try write("B", to: "skills/b/SKILL.md")
        try write("A", to: "shared/a/SKILL.md")
        try write("Hidden", to: "skills/.stfolder/SKILL.md")
        try write("Notes", to: "skills/notes/README.md")
        try write("Loose", to: "skills/README.md")
        try FileManager.default.createSymbolicLink(at: root.appending(path: "a"),
                                                   withDestinationURL: base.appending(path: "shared/a"))
        try FileManager.default.createSymbolicLink(at: root.appending(path: "broken"),
                                                   withDestinationURL: base.appending(path: "shared/none"))
        let folder = SkillFolder(directory: root)
        try await wait { folder.skills != nil }
        #expect(folder.skills == [Skill(id: "a", markdown: "A"), Skill(id: "b", markdown: "B")])
        #expect(folder.warning == nil)
    }

    @Test func followsNewChangedAndRemovedSkillsAndLinkTargets() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try write("1", to: "skills/one/SKILL.md")
        try write("Linked", to: "shared/link/SKILL.md")
        try FileManager.default.createSymbolicLink(at: root.appending(path: "link"),
                                                   withDestinationURL: base.appending(path: "shared/link"))
        let folder = SkillFolder(directory: root)
        try await wait { folder.skills?.count == 2 }
        try write("2", to: "skills/two/SKILL.md")
        try await wait { folder.skills?.map(\.id) == ["link", "one", "two"] }
        try write("Changed", to: "shared/link/SKILL.md")
        try await wait { folder.skills?.first?.markdown == "Changed" }
        try FileManager.default.removeItem(at: root.appending(path: "one"))
        try await wait { folder.skills?.map(\.id) == ["link", "two"] }
    }

    @Test func badReadsKeepTheLastGoodSkills() async throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try write("Good", to: "skills/one/SKILL.md")
        let folder = SkillFolder(directory: root)
        try await wait { folder.skills?.count == 1 }
        let file = root.appending(path: "one/SKILL.md")
        try Data([0xff, 0xfe, 0xff]).write(to: file)
        try await wait { folder.warning == "Couldn’t read one." }
        #expect(folder.skills == [Skill(id: "one", markdown: "Good")])
        try FileManager.default.moveItem(at: root, to: base.appending(path: "away"))
        folder.refresh()
        try await wait { folder.warning == "Couldn’t read the skill folder." }
        #expect(folder.skills == [Skill(id: "one", markdown: "Good")])
        try write("Back", to: "skills/one/SKILL.md")
        folder.refresh()
        try await wait { folder.skills == [Skill(id: "one", markdown: "Back")] && folder.warning == nil }
    }

    @Test func aMissingFolderIsNotAnEmptyLibrary() async throws {
        let folder = SkillFolder(directory: root)
        try await wait { folder.warning != nil }
        #expect(folder.skills == nil)
    }
}
