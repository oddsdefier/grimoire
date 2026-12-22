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
    let isDraft: Bool

    var body: some View {
        Image(systemName: isDraft ? "scroll" : "scroll.fill")
            .resizable()
            .scaledToFit()
            .fontWeight(contrast == .increased ? .regular : .light)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
#endif
