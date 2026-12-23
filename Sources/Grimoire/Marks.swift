#if os(macOS)
import AppKit
import SwiftUI

func grimoireMenuIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        let book = CGMutablePath()
        book.addRoundedRect(in: CGRect(x: 2, y: 1, width: 14, height: 16), cornerWidth: 2, cornerHeight: 2)
        // Cut the pages, spine and star out of the cover.
        book.addRoundedRect(in: CGRect(x: 4, y: 13, width: 11, height: 2), cornerWidth: 1, cornerHeight: 1)
        book.addRect(CGRect(x: 5, y: 1, width: 1, height: 11))
        book.move(to: CGPoint(x: 11, y: 2.5))
        book.addQuadCurve(to: CGPoint(x: 15, y: 7), control: CGPoint(x: 11.5, y: 6.5))
        book.addQuadCurve(to: CGPoint(x: 11, y: 11.5), control: CGPoint(x: 11.5, y: 7.5))
        book.addQuadCurve(to: CGPoint(x: 7, y: 7), control: CGPoint(x: 10.5, y: 7.5))
        book.addQuadCurve(to: CGPoint(x: 11, y: 2.5), control: CGPoint(x: 10.5, y: 6.5))
        book.closeSubpath()
        context.addPath(book)
        context.setFillColor(NSColor.black.cgColor)
        context.fillPath(using: .evenOdd)
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Grimoire"
    return image
}

struct SpellMark: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Image(systemName: "scroll")
            .resizable()
            .scaledToFit()
            .fontWeight(contrast == .increased ? .regular : .light)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Two round cards, 13 pt wide. They give way to a check after a copy.
/// The system copy symbols have sharp corners.
struct CopyMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let copied: Bool

    var body: some View {
        ZStack {
            Self.cards.fill().frame(width: 13, height: 13)
                .opacity(copied ? 0 : 1)
                .scaleEffect(copied && !reduceMotion ? 0.8 : 1)
            Image(systemName: "checkmark")
                .font(.system(size: 13))
                .foregroundStyle(Color.brandMark)
                .opacity(copied ? 1 : 0)
                .scaleEffect(copied || reduceMotion ? 1 : 0.8)
        }
        .accessibilityHidden(true)
    }

    private static let cards: Path = {
        func card(_ rect: CGRect, _ radius: CGFloat) -> Path { Path(roundedRect: rect, cornerRadius: radius, style: .continuous) }
        let front = card(CGRect(x: 0, y: 4, width: 9, height: 9), 3)
        // The cut is 1 pt wider than the front card, so a gap keeps the two apart.
        let cut = card(CGRect(x: -1, y: 3, width: 11, height: 11), 4)
        var cards = card(CGRect(x: 4, y: 0, width: 9, height: 9), 3).subtracting(cut)
        cards.addPath(front)
        return cards
    }()
}
#endif
