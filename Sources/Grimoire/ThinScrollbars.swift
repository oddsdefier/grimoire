#if os(macOS)
import AppKit
import SwiftUI

extension View {
    /// Gives the nearest scroll view thin, dim scrollbars. Apply it to the scrolled content, or to a
    /// control that scrolls by itself, such as `TextEditor` or `Form`.
    func thinScrollbars(onInstall: ((NSScrollView) -> Void)? = nil) -> some View {
        background(ScrollbarInstaller(onInstall: onInstall).allowsHitTesting(false).accessibilityHidden(true))
    }
}

private final class ThinScroller: NSScroller {
    private static let thickness: CGFloat = 4

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(for controlSize: ControlSize, scrollerStyle: Style) -> CGFloat { 10 }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        var knob = rect(for: .knob)
        if bounds.height > bounds.width {
            knob = NSRect(x: bounds.maxX - Self.thickness - 3, y: knob.minY + 2,
                          width: Self.thickness, height: knob.height - 4)
        } else {
            let y = isFlipped ? bounds.maxY - Self.thickness - 3 : 3
            knob = NSRect(x: knob.minX + 2, y: y, width: knob.width - 4, height: Self.thickness)
        }
        NSColor.labelColor.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: knob, xRadius: Self.thickness / 2, yRadius: Self.thickness / 2).fill()
    }
}

private struct ScrollbarInstaller: NSViewRepresentable {
    let onInstall: ((NSScrollView) -> Void)?

    func makeNSView(context: Context) -> InstallerView { InstallerView() }
    func updateNSView(_ view: InstallerView, context: Context) { view.onInstall = onInstall }

    final class InstallerView: NSView {
        var onInstall: ((NSScrollView) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // SwiftUI can add the scroll view after this view, so wait for the current update to end.
            DispatchQueue.main.async { [weak self] in self?.install() }
        }

        private func install() {
            guard window != nil, let scrollView = enclosingScrollView ?? neighbour() else { return }
            onInstall?(scrollView)
            if scrollView.hasVerticalScroller, !(scrollView.verticalScroller is ThinScroller) {
                scrollView.verticalScroller = ThinScroller()
            }
            if scrollView.hasHorizontalScroller, !(scrollView.horizontalScroller is ThinScroller) {
                scrollView.horizontalScroller = ThinScroller()
            }
        }

        /// The closest scroll view beside this view, for controls that own their scroll view.
        private func neighbour() -> NSScrollView? {
            var ancestor = superview
            while let view = ancestor {
                if let found = Self.scrollView(in: view) { return found }
                ancestor = view.superview
            }
            return nil
        }

        private static func scrollView(in view: NSView) -> NSScrollView? {
            for child in view.subviews {
                if let found = child as? NSScrollView ?? scrollView(in: child) { return found }
            }
            return nil
        }
    }
}
#endif
