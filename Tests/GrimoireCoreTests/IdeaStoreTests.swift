import Foundation
import Testing
@testable import GrimoireCore

@MainActor
struct IdeaStoreTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var folder: URL { base.appending(path: "Ideas") }
    private var bin: URL { base.appending(path: "Bin") }

    private func store(_ seconds: Double = 0) -> IdeaStore {
        let bin = bin
        return IdeaStore(directory: folder, trash: { file in
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let target = bin.appending(path: file.lastPathComponent)
            try FileManager.default.moveItem(at: file, to: target)
            return target
        }, now: { Date(timeIntervalSince1970: 1_800_000_000 + seconds) })
    }

    private func names(_ url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    @Test func titleIsTheFirstLineWithTextAndThePromptHasTheFullIdea() {
        #expect(Idea(id: "", text: "\n  ## Release notes \nFrom git").title == "Release notes")
        #expect(Idea(id: "", text: " \n#\n").title == "New idea")
        #expect(Idea(id: "", text: "\nRelease notes\nFrom git\n").prompt == """
        Create a new agent skill from this idea.
        Check the existing skills first. If one overlaps, tell me before you write.

        Release notes
        From git
        """)
    }

    @Test func eachEditIsSavedAndTheNewestIdeaIsFirst() {
        defer { try? FileManager.default.removeItem(at: base) }
        let first = store()
        let old = first.create("Old")
        let later = store(60)
        let new = later.create()
        later.update(new, text: "New")
        later.update(old, text: "Old, edited")
        #expect(later.ideas.map(\.text) == ["New", "Old, edited"])
        #expect(store().ideas == later.ideas)
    }

    @Test func ideasFromTheSameSecondKeepSeparateFiles() {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        #expect(ideas.create("One") != ideas.create("Two"))
        #expect(store().ideas.map(\.text) == ["Two", "One"])
    }

    @Test func aBlankIdeaLeavesNoFileAndIsUsedAgain() {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let blank = ideas.create()
        #expect(ideas.create() == blank)
        ideas.reload()
        #expect(ideas.ideas.map(\.id) == [blank])
        #expect(names(folder).isEmpty)
        #expect(ideas.create("Text") == blank)
        #expect(names(folder).count == 1)
        _ = ideas.create()
        ideas.discardBlanks()
        #expect(ideas.ideas.map(\.text) == ["Text"])
    }

    @Test func anIdeaThatLosesItsTextGoesToTheTrashWithItsLastText() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let id = ideas.create("Keep me")
        ideas.update(id, text: "  ")
        ideas.reload()
        #expect(ideas.ideas.map(\.text) == ["  "])
        ideas.discardBlanks(except: id)
        #expect(ideas.ideas.count == 1)
        ideas.discardBlanks()
        #expect(ideas.ideas.isEmpty)
        #expect(names(folder).isEmpty)
        #expect(try String(contentsOf: bin.appending(path: id + ".md"), encoding: .utf8) == "Keep me")
    }

    @Test func deleteMovesTheFileToTheTrashAndAFailureKeepsTheIdea() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let id = ideas.create("One")
        let stuck = IdeaStore(directory: folder, trash: { _ in throw CocoaError(.fileWriteNoPermission) })
        #expect(throws: CocoaError.self) { try stuck.delete(id) }
        #expect(stuck.ideas.count == 1)
        try ideas.delete(id)
        #expect(ideas.ideas.isEmpty)
        #expect(names(bin) == [id + ".md"])
    }

    @Test func restoreBringsBackTheLastDeletedIdeaOnce() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let first = ideas.create("One")
        let second = ideas.create("Two")
        let third = ideas.create("Three")
        try ideas.delete(first)
        try ideas.delete(second)
        #expect(ideas.restore() == second)
        #expect(ideas.ideas.map(\.id) == [third, second])
        #expect(names(folder) == [third + ".md", second + ".md"].sorted())
        #expect(names(bin) == [first + ".md"])
        #expect(ideas.restore() == nil)
    }

    @Test func restoreWritesTheTextWhenTheTrashIsEmpty() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let id = ideas.create("One")
        try ideas.delete(id)
        try FileManager.default.removeItem(at: bin)
        #expect(ideas.restore() == id)
        #expect(store().ideas.map(\.text) == ["One"])
    }

    @Test func restoreNeverReplacesAnotherIdea() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let id = ideas.create("One")
        try ideas.delete(id)
        #expect(ideas.create("Two") == id)
        let restored = try #require(ideas.restore())
        #expect(restored != id)
        #expect(Set(store().ideas.map(\.text)) == ["One", "Two"])
    }

    @Test func discardingBlanksKeepsTheUndo() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let id = ideas.create("One")
        try ideas.delete(id)
        _ = ideas.create("")
        ideas.discardBlanks()
        #expect(ideas.restore() == id)
        #expect(ideas.ideas.map(\.text) == ["One"])
    }

    @Test func aFailedSaveKeepsTheTextAndRunsAgain() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // A file in place of the folder makes each save fail.
        try Data().write(to: folder)
        let ideas = store()
        _ = ideas.create("Do not lose me")
        ideas.reload()
        #expect(ideas.ideas.map(\.text) == ["Do not lose me"])
        #expect(ideas.warning == "Couldn’t save the idea. Check disk space.")
        try FileManager.default.removeItem(at: folder)
        ideas.reload()
        #expect(ideas.warning == nil)
        #expect(store().ideas.map(\.text) == ["Do not lose me"])
    }

    @Test func aMissingFolderOnlyWarnsAfterAnIdeaWasSaved() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        _ = ideas.create()
        ideas.reload()
        #expect(ideas.warning == nil)
        let id = ideas.create("Original")
        try FileManager.default.moveItem(at: folder, to: bin)
        ideas.reload()
        #expect(ideas.ideas == [Idea(id: id, text: "Original")])
        #expect(ideas.warning != nil)
        #expect(ideas.isReadOnly(id))
        try FileManager.default.moveItem(at: bin, to: folder)
        ideas.reload()
        #expect(ideas.warning == nil)
        #expect(!ideas.isReadOnly(id))
    }

    @Test func newDraftWaitsForTheMissingIdeasFolder() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let original = ideas.create("Original")
        try FileManager.default.moveItem(at: folder, to: bin)
        ideas.reload()
        let draft = ideas.create("Draft")
        ideas.reload()
        #expect(ideas.ideas.map(\.id) == [draft, original])
        #expect(ideas.isReadOnly(original))
        #expect(ideas.warning?.contains("Restore the Ideas folder") == true)
        try #require(!FileManager.default.fileExists(atPath: folder.path))

        try FileManager.default.moveItem(at: bin, to: folder)
        ideas.reload()
        #expect(ideas.warning == nil)
        #expect(store().ideas.map(\.text) == ["Draft", "Original"])
    }

    @Test func reloadKeepsTheLastReadableIdeaUntilItsFileRecovers() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let id = ideas.create("Original")
        let file = folder.appending(path: id + ".md")
        try Data([0xff]).write(to: file)
        ideas.reload()
        #expect(ideas.ideas == [Idea(id: id, text: "Original")])
        #expect(ideas.warning != nil)
        #expect(ideas.isReadOnly(id))
        ideas.update(id, text: "Overwrite")
        #expect(throws: CocoaError.self) { try ideas.delete(id) }
        #expect(try Data(contentsOf: file) == Data([0xff]))

        try Data("Recovered".utf8).write(to: file)
        ideas.reload()
        #expect(ideas.ideas == [Idea(id: id, text: "Recovered")])
        #expect(ideas.warning == nil)
        #expect(!ideas.isReadOnly(id))
        try FileManager.default.removeItem(at: file)
        ideas.reload()
        #expect(ideas.ideas.isEmpty)
    }

    @Test func reloadFindsOutsideChangesAndSkipsUnreadableFiles() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let ideas = store()
        let id = ideas.create("One")
        try Data("Outside".utf8).write(to: folder.appending(path: id + ".md"))
        try Data([0xff, 0xfe, 0xff]).write(to: folder.appending(path: "Bad.md"))
        ideas.reload()
        #expect(ideas.ideas.map(\.text) == ["Outside"])
        #expect(ideas.warning == "Couldn’t read some ideas.")
    }
}
