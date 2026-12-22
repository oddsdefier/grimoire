import Foundation
import Testing
@testable import GrimoireCore

@Test @MainActor func preferencesRestoreSourcesSelectionAndShortcut() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Settings.json")
    let settings = Preferences(file: file)
    #expect(settings.warning == nil)
    #expect(settings.activeSource == nil)
    let vps = try Source(name: "VPS", hostname: "server.example.ts.net")
    let laptop = try Source(name: "Laptop", hostname: "mac.example.ts.net")
    try settings.save(vps)
    try settings.save(laptop)
    let shortcut = Shortcut(code: 49, modifiers: [.control, .option], key: "Space")
    try settings.setShortcut(shortcut)
    let reopened = Preferences(file: file)
    #expect(reopened.sources == [vps, laptop])
    #expect(reopened.activeSource == laptop)
    #expect(reopened.shortcut == shortcut)
    let renamed = try Source(name: "Work laptop", hostname: laptop.host)
    try reopened.save(renamed)
    #expect(reopened.sources == [vps, renamed])
    try reopened.select(vps.id)
    try reopened.remove(renamed.id)
    #expect(reopened.activeSource == vps)
    try reopened.remove(vps.id)
    #expect(Preferences(file: file).activeSource == nil)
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

@Test @MainActor func eachLibraryKeepsItsOwnPins() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Settings.json")
    let settings = Preferences(file: file)
    try settings.setPinned(true, "local")
    let source = try Source(name: "VPS", hostname: "server.example.ts.net")
    try settings.save(source)
    #expect(settings.pins.isEmpty)
    try settings.setPinned(true, "review")
    try settings.setPinned(true, "commit")
    try settings.setPinned(false, "review")

    let reopened = Preferences(file: file)
    #expect(reopened.pins == ["commit"])
    try reopened.remove(source.id)
    #expect(reopened.pins == ["local"])
    // A source that comes back starts without old pins.
    try reopened.save(source)
    #expect(reopened.pins.isEmpty)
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
