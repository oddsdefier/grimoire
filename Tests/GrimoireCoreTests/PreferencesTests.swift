import Foundation
import Testing
@testable import GrimoireCore

@Test @MainActor func preferencesRestoreTheShortcutAndPins() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Settings.json")
    let settings = Preferences(file: file)
    #expect(settings.warning == nil)
    #expect(settings.pins.isEmpty)
    let shortcut = Shortcut(code: 49, modifiers: [.control, .option], key: "Space")
    try settings.setShortcut(shortcut)
    try settings.setPinned(true, "review")
    try settings.setPinned(true, "commit")
    try settings.setPinned(false, "review")
    let reopened = Preferences(file: file)
    #expect(reopened.shortcut == shortcut)
    #expect(reopened.pins == ["commit"])
}

@Test @MainActor func settingsFromTheSourceVersionKeepTheShortcut() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Settings.json")
    let old = #"{"sources":[{"name":"A","host":"a.example.ts.net"}],"activeID":"a","pins":{"a":["x"]},"shortcut":{"code":5,"modifiers":8,"key":"G"}}"#
    try Data(old.utf8).write(to: file)
    let settings = Preferences(file: file)
    #expect(settings.warning == nil)
    #expect(settings.shortcut == Shortcut(code: 5, modifiers: .command, key: "G"))
    #expect(settings.pins.isEmpty)
}

@Test @MainActor func settingsWarningHidesTheFilePath() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Settings.json")
    try Data("broken".utf8).write(to: file)
    let warning = try #require(Preferences(file: file).warning)
    #expect(!warning.contains("/"))
}

@Test @MainActor func dockSettingDefaultsOnForOlderSettingsAndPersists() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Settings.json")
    try Data(#"{"sources":[],"activeID":"","shortcut":"⌥⌘K"}"#.utf8).write(to: file)
    let settings = Preferences(file: file)
    #expect(settings.warning == nil)
    #expect(settings.shortcut.label == "⌥⌘K")
    #expect(settings.showsInDock)
    #expect(settings.pins.isEmpty)
    try settings.setShowsInDock(false)
    #expect(!Preferences(file: file).showsInDock)
}

@Test @MainActor func badSettingsAreNotOverwrittenAndFailedWritesDontChangeState() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Settings.json")
    let bad = Data("broken data".utf8)
    try bad.write(to: file)
    let settings = Preferences(file: file)
    #expect(settings.warning != nil)
    #expect(throws: CocoaError.self) { try settings.setShortcut(.off) }
    #expect(try Data(contentsOf: file) == bad)
    let impossiblePath = file.appending(path: "Settings.json")
    let unwritable = Preferences(file: impossiblePath)
    #expect(throws: CocoaError.self) { try unwritable.setShortcut(.off) }
    #expect(unwritable.shortcut == .standard)
    #expect(throws: CocoaError.self) { try unwritable.setPinned(true, "review") }
    #expect(unwritable.pins.isEmpty)
}
