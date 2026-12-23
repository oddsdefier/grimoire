#if os(macOS)
import SwiftUI

/// Every text size in the app: 12, 13, 15, 17, 20. Pick a role, not a size.
/// The interface uses regular weight only. Spell text uses medium for emphasis.
extension Font {
    /// Status lines, bylines, hints, and labels.
    static let uiCaption = Font.system(size: 12)
    /// Rows and short descriptions. It matches the system controls.
    static let uiBody = Font.system(size: 13)
    static let uiButton = Font.system(size: 13)
    static let uiSearch = Font.system(size: 15)
    /// Pane and section titles.
    static let uiHeading = Font.system(size: 15)
    /// The spell title. Its colors need larger letters than a plain heading.
    static let uiSpellTitle = Font.system(size: 17)
    /// Sheet titles.
    static let uiTitle = Font.system(size: 20)

    /// Spell text. It matches the rows beside it.
    static let reading = Font.system(size: 13)
    static let readingStrong = Font.system(size: 13, weight: .medium)
    static let readingCode = Font.system(size: 12, design: .monospaced)
}

/// The same spell text sizes for AppKit.
extension NSFont {
    static var reading: NSFont { NSFont.systemFont(ofSize: 13) }
    static var readingStrong: NSFont { NSFont.systemFont(ofSize: 13, weight: .medium) }
    static var readingCode: NSFont { NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) }
    static func readingHeading(_ level: Int) -> NSFont {
        let size: CGFloat = switch level {
        case 1: 17
        case 2: 15
        default: 13
        }
        return .systemFont(ofSize: size, weight: .medium)
    }
}

extension Color {
    /// Indigo fill for the selected row and the main button. White text on it gives at least 5:1.
    static let brandFill = adaptive(light: 0x4B45C6, dark: 0x5751D3)
    /// Indigo for small marks on the window background.
    static let brandMark = adaptive(light: 0x4B45C6, dark: 0xA5A1FF)
    /// Indigo for link text. It is lighter in dark mode, because thin text needs more contrast.
    static let brandText = adaptive(light: 0x4B45C6, dark: 0xBDBAFF)

    /// Error text at 12 pt. The system red is too weak at this size.
    static let errorText = adaptive(light: 0xB3261E, dark: 0xFF8A7A)

    /// The spell title goes from cyan to violet, pink and orange.
    /// All four colors have about the same brightness, so no letter fades.
    static let spellTitle = LinearGradient(
        gradient: Gradient(colors: [
            adaptive(light: 0x03556E, dark: 0x7FDFFA),
            adaptive(light: 0x5B2FAB, dark: 0xD0BCFF),
            adaptive(light: 0x961B5E, dark: 0xFFB0D0),
            adaptive(light: 0x8A3700, dark: 0xFFB98A),
        ]),
        startPoint: .leading, endPoint: .trailing)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    /// Supporting text. The system secondary color gives only about 3:1 in light mode, and small text needs 4.5:1.
    static let quietText = Color(nsColor: NSColor(name: nil) { appearance in
        let names: [NSAppearance.Name] = [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]
        return appearance.bestMatch(from: names) == .aqua ? NSColor.black.withAlphaComponent(0.65) : .secondaryLabelColor
    })
}
#endif
