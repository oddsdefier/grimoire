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
    /// Sheet titles.
    static let uiTitle = Font.system(size: 20)

    /// The spell editor.
    static let uiEditor = Font.system(size: 13, design: .monospaced)

    /// Spell text. It matches the rows beside it.
    static let reading = Font.system(size: 13)
    static let readingStrong = Font.system(size: 13, weight: .medium)
    static let readingCode = Font.system(size: 12, design: .monospaced)
    static func readingHeading(_ level: Int, design: Font.Design = .default) -> Font {
        let size: CGFloat = switch level {
        case 1: 17
        case 2: 15
        default: 13
        }
        return .system(size: size, weight: .medium, design: design)
    }
}

extension Color {
    /// Supporting text. The system secondary color gives only about 3:1 in light mode, and small text needs 4.5:1.
    static let quietText = Color(nsColor: NSColor(name: nil) { appearance in
        let names: [NSAppearance.Name] = [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]
        return appearance.bestMatch(from: names) == .aqua ? NSColor.black.withAlphaComponent(0.65) : .secondaryLabelColor
    })
}
#endif
