import Foundation
import Testing
@testable import GrimoireCore

@Test func shortcutLabelFollowsTheMenuOrder() {
    #expect(Shortcut(code: 49, modifiers: [.command, .shift, .option, .control], key: "Space").label == "⌃⌥⇧⌘Space")
    #expect(Shortcut.standard.label == "⌥⌘G")
    #expect(Shortcut.off.label == "Off")
    #expect(Shortcut.Modifiers([.command, .control]).label == "⌃⌘")
}

@Test func onlyShortcutsThatTypeTextAreRefused() {
    #expect(Shortcut(code: 5, modifiers: [], key: "G").problem != nil)
    #expect(Shortcut(code: 5, modifiers: .shift, key: "G").problem != nil)
    for modifiers in [Shortcut.Modifiers.command, .control, .option, [.shift, .command]] {
        #expect(Shortcut(code: 5, modifiers: modifiers, key: "G").problem == nil)
    }
    #expect(Shortcut(code: 96, modifiers: [], key: "F5").problem == nil)
    #expect(Shortcut.off.problem == nil)
}

@Test func shortcutsThatReplaceOtherKeysWarn() {
    #expect(Shortcut(code: 5, modifiers: .command, key: "G").warning == "Replaces ⌘G in other apps.")
    #expect(Shortcut(code: 15, modifiers: [.shift, .command], key: "R").warning == "Replaces ⇧⌘R in Grimoire.")
    #expect(Shortcut(code: 5, modifiers: .option, key: "G").warning == "⌥G no longer types a character.")
    #expect(Shortcut(code: 49, modifiers: [.shift, .command], key: "Space").warning == nil)
    #expect(Shortcut(code: 96, modifiers: [], key: "F5").warning == nil)
    #expect(Shortcut.standard.warning == nil)
    #expect(Shortcut.off.warning == nil)
}

@Test func shortcutsFromOlderVersionsStillLoad() throws {
    let old = try JSONDecoder().decode([Shortcut].self, from: Data(#"["⌥⌘G","⌥⌘K","⌥⌘J","Off"]"#.utf8))
    #expect(old.map(\.label) == ["⌥⌘G", "⌥⌘K", "⌥⌘J", "Off"])
    #expect(old.map(\.code) == [5, 40, 38, 0])
    #expect(try JSONDecoder().decode([Shortcut].self, from: JSONEncoder().encode(old)) == old)
}
