import Foundation
import Testing
@testable import GrimoireCore

@Test @MainActor func localDraftsPersistOfflineAndKeepStableIDs() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LocalLibrary(directory: directory)
    #expect(store.skills.isEmpty)
    #expect(store.warning == nil)
    var draft = LocalSkill()
    let error = #expect(throws: LocalLibraryError.self) { try store.save(draft) }
    #expect(error?.localizedDescription == "Give this spell a name before saving.")
    draft.name = "  My skill  "
    draft.markdown = "Unfinished"
    try store.save(draft)
    let reopened = LocalLibrary(directory: directory)
    var restored = try #require(reopened.skills.first)
    #expect(restored.id == draft.id)
    #expect(restored.name == "My skill")
    #expect(restored.stage == .draft)
    #expect(restored.markdown == "Unfinished")
    restored.markdown = "Reviewed"
    restored.stage = .ready
    try reopened.save(restored)
    try Data("damaged".utf8).write(to: directory.appending(path: "damaged.json"))
    store.reload()
    #expect(store.skills == [restored])
    #expect(store.warning != nil)
    try store.delete(restored.id)
    #expect(LocalLibrary(directory: directory).skills.isEmpty)
}
