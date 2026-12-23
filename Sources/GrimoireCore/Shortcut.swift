import Foundation

/// The global shortcut that opens and closes the panel.
public struct Shortcut: Equatable, Sendable {
    public struct Modifiers: OptionSet, Codable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Self(rawValue: 1)
        public static let option = Self(rawValue: 2)
        public static let shift = Self(rawValue: 4)
        public static let command = Self(rawValue: 8)

        /// The symbols in the order that macOS menus use.
        public var label: String {
            let symbols: [(Self, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            return symbols.filter { contains($0.0) }.map(\.1).joined()
        }
    }

    /// The macOS virtual key code: a place on the keyboard, not a letter.
    public let code: UInt16
    public let modifiers: Modifiers
    /// The name of the key, such as "G" or "Space". It is empty when the shortcut is off.
    public let key: String

    public init(code: UInt16, modifiers: Modifiers, key: String) {
        self.code = code
        self.modifiers = modifiers
        self.key = key
    }

    public static let standard = Shortcut(code: 5, modifiers: [.option, .command], key: "G")
    public static let off = Shortcut(code: 0, modifiers: [], key: "")

    public var isOff: Bool { key.isEmpty }

    public var label: String { isOff ? "Off" : modifiers.label + key }

    /// Says why this shortcut cannot work. Nil means the user can choose it.
    public var problem: String? {
        if isOff || Self.functionKeys.contains(code) { return nil }
        // These keys type text, so every app needs them.
        return modifiers.isSubset(of: .shift) ? "Add ⌘, ⌃, or ⌥." : nil
    }

    /// Says what the user loses with this shortcut. Nil means no known loss.
    public var warning: String? {
        if isOff || Self.functionKeys.contains(code) { return nil }
        if Self.ownCommands.contains(label) { return "Replaces \(label) in Grimoire." }
        if modifiers == .command { return "Replaces \(label) in other apps." }
        if modifiers.isSubset(of: [.option, .shift]) { return "\(label) no longer types a character." }
        return nil
    }

    /// F1 to F20.
    private static let functionKeys: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90
    ]
    private static let ownCommands: Set<String> = ["⇧⌘R", "⇧⌘Z", "⌥⌘H"]
}

extension Shortcut: Codable {
    private enum CodingKeys: CodingKey { case code, modifiers, key }

    public init(from decoder: Decoder) throws {
        // Older versions saved one of four names.
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            switch name {
            case "⌥⌘G": self = .standard
            case "⌥⌘K": self.init(code: 40, modifiers: [.option, .command], key: "K")
            case "⌥⌘J": self.init(code: 38, modifiers: [.option, .command], key: "J")
            case "Off": self = .off
            default: throw CocoaError(.coderReadCorrupt)
            }
            return
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(code: try values.decode(UInt16.self, forKey: .code),
                  modifiers: try values.decode(Modifiers.self, forKey: .modifiers),
                  key: try values.decode(String.self, forKey: .key))
    }
}
