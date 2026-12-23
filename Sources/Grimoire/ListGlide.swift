#if os(macOS)
import AppKit
import Combine
import GrimoireCore
import QuartzCore
import SwiftUI

/// Moves the list highlight and the list itself on one clock, so they never drift apart.
@MainActor
final class ListGlide: NSObject {
    static let rowHeight: CGFloat = 30
    static let rowGap: CGFloat = 2
    private static let pitch = rowHeight + rowGap

    /// Only the highlight reads this, because it changes on each frame.
    @MainActor final class Highlight: ObservableObject {
        @Published fileprivate(set) var y: CGFloat = 0
    }

    /// The row under the highlight. Its text turns white when the highlight gets there.
    @MainActor final class Covered: ObservableObject {
        @Published fileprivate(set) var row = 0
    }

    /// The single row allowed to show hover UI. Cleared while scrolling so pins do not flash past a still pointer.
    @MainActor final class Hovered: ObservableObject {
        @Published fileprivate(set) var id: String?
    }

    let highlight = Highlight()
    let covered = Covered()
    let hovered = Hovered()
    private(set) var row = 0
    var onArrival: () -> Void = {}

    private weak var scrollView: NSScrollView?
    private var mark = SpringGlide()
    private var scroll: SpringGlide?
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var lastScrollY: CGFloat = 0
    private var hoverGate = HoverGate()
    private nonisolated(unsafe) var mouseMonitor: Any?

    var isMoving: Bool { link != nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
    }

    func attach(_ view: NSScrollView) {
        guard view !== scrollView else { return }
        NotificationCenter.default.removeObserver(self)
        scrollView = view
        lastScrollY = view.contentView.bounds.minY
        view.contentView.postsBoundsChangedNotifications = true
        // The trackpad always wins over a key scroll.
        NotificationCenter.default.addObserver(self, selector: #selector(liveScrollStarted),
                                               name: NSScrollView.willStartLiveScrollNotification, object: view)
        NotificationCenter.default.addObserver(self, selector: #selector(liveScrollEnded),
                                               name: NSScrollView.didEndLiveScrollNotification, object: view)
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                               name: NSView.boundsDidChangeNotification, object: view.contentView)
    }

    func setPointer(in id: String, inside: Bool) {
        if inside {
            if hoverGate.isSuppressed {
                let pointer = NSEvent.mouseLocation
                hoverGate.pointerMoved(x: pointer.x, y: pointer.y, at: CACurrentMediaTime())
                if !hoverGate.isSuppressed { stopMouseMonitor() }
            }
            hoverGate.pointerEntered(id)
        } else {
            hoverGate.pointerExited(id)
        }
        syncHover()
    }

    func clearHover() {
        hoverGate.reset()
        syncHover()
        stopMouseMonitor()
    }

    /// Returns false when the row is too far to follow by eye. Then the caller must leap.
    func glide(to row: Int) -> Bool {
        guard let scrollView, scrollView.contentView.isFlipped else { return false }
        let clip = scrollView.contentView
        let target = CGFloat(row) * Self.pitch
        guard abs(target - mark.position) < clip.bounds.height else { return false }
        self.row = row
        suppressHover()
        mark.aim(at: target)

        let heading = scroll?.target ?? clip.bounds.minY
        let end = offset(showing: row, from: heading, in: clip)
        if end != heading {
            var next = scroll ?? SpringGlide(at: clip.bounds.minY)
            next.aim(at: end)
            scroll = next
        }

        if link == nil {
            lastFrame = CACurrentMediaTime()
            link = scrollView.displayLink(target: self, selector: #selector(frame))
            link?.add(to: .main, forMode: .common)
        }
        return true
    }

    /// Moves to the row at once, and scrolls the list to it.
    func leap(to row: Int) {
        suppressHover()
        jump(to: row)
        guard let scrollView else { return }
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: offset(showing: row, from: clip.bounds.minY, in: clip)))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Moves the highlight only.
    func jump(to row: Int) {
        self.row = row
        mark = SpringGlide(at: CGFloat(row) * Self.pitch)
        scroll = nil
        show()
        finish()
    }

    @objc private func liveScrollStarted() {
        scroll = nil
        let pointer = NSEvent.mouseLocation
        hoverGate.setLiveScrolling(true, pointerX: pointer.x, pointerY: pointer.y, at: CACurrentMediaTime())
        syncHover()
        startMouseMonitor()
    }

    @objc private func liveScrollEnded() {
        let pointer = NSEvent.mouseLocation
        hoverGate.setLiveScrolling(false, pointerX: pointer.x, pointerY: pointer.y, at: CACurrentMediaTime())
        syncHover()
    }

    @objc private func boundsChanged() {
        guard let clip = scrollView?.contentView else { return }
        let y = clip.bounds.minY
        guard abs(y - lastScrollY) >= 0.25 else { return }
        lastScrollY = y
        suppressHover()
    }

    private func suppressHover() {
        let pointer = NSEvent.mouseLocation
        hoverGate.scrolled(pointerX: pointer.x, pointerY: pointer.y, at: CACurrentMediaTime())
        syncHover()
        startMouseMonitor()
    }

    private func handleMouseMoved() {
        let pointer = NSEvent.mouseLocation
        hoverGate.pointerMoved(x: pointer.x, y: pointer.y, at: CACurrentMediaTime())
        syncHover()
        if !hoverGate.isSuppressed { stopMouseMonitor() }
    }

    private func syncHover() {
        if hovered.id != hoverGate.hoveredID { hovered.id = hoverGate.hoveredID }
    }

    private func startMouseMonitor() {
        guard mouseMonitor == nil else { return }
        scrollView?.window?.acceptsMouseMovedEvents = true
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            MainActor.assumeIsolated { self?.handleMouseMoved() }
            return event
        }
    }

    private func stopMouseMonitor() {
        guard let mouseMonitor else { return }
        NSEvent.removeMonitor(mouseMonitor)
        self.mouseMonitor = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        // A late frame must not cause a jump.
        let elapsed = min(max(link.targetTimestamp - lastFrame, 0), 1.0 / 30)
        lastFrame = link.targetTimestamp
        mark.advance(by: elapsed)
        scroll?.advance(by: elapsed)
        show()
        if let scroll, let scrollView {
            let clip = scrollView.contentView
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: onPixel(scroll.position)))
            scrollView.reflectScrolledClipView(clip)
            if !scroll.isActive { self.scroll = nil }
        }
        if !mark.isActive, scroll == nil { finish() }
    }

    /// The nearest scroll position that keeps the row clear of the top edge and the bottom fade.
    private func offset(showing row: Int, from start: CGFloat, in clip: NSClipView) -> CGFloat {
        let top = CGFloat(row) * Self.pitch
        let bottom = top + Layout.listInset + Self.rowHeight + Layout.listFade + Self.rowGap
        var wanted = clip.bounds
        wanted.origin.y = min(max(start, bottom - clip.bounds.height), top)
        return clip.constrainBoundsRect(wanted).minY
    }

    private func show() {
        let y = onPixel(mark.position)
        if highlight.y != y { highlight.y = y }
        let under = Int((mark.position / Self.pitch).rounded())
        if covered.row != under { covered.row = under }
    }

    private func finish() {
        link?.invalidate()
        link = nil
        onArrival()
    }

    private func onPixel(_ value: CGFloat) -> CGFloat {
        let scale = scrollView?.window?.backingScaleFactor ?? 2
        return (value * scale).rounded() / scale
    }
}

/// The one highlight behind the rows. It carries the copy hint, so the two always move together.
struct ListHighlight: View {
    @ObservedObject var position: ListGlide.Highlight
    let listFocused: Bool
    let copies: Int
    let copied: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(listFocused ? Color.brandFill : Color.brandMark.opacity(0.14))
            .overlay {
                CopySheen(trigger: copies, active: copied,
                          light: listFocused || scheme == .dark ? .white : .brandMark,
                          strength: 0.32, cornerRadius: 6)
            }
            .overlay(alignment: .trailing) {
                KeyHint(keys: "⌘C")
                    .foregroundStyle(listFocused ? Color.white : .quietText)
                    .fixedSize()
                    .padding(.trailing, 8)
            }
            .frame(height: ListGlide.rowHeight)
            .offset(y: position.y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
#endif
