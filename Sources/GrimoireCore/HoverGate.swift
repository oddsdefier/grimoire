import Foundation

/// Suppresses row hover while the list scrolls under a stationary or wobbling pointer,
/// then restores hover on the row under the pointer once the user intentionally moves it.
package struct HoverGate: Sendable {
    /// Window after a scroll tick where small mouse-wheel hand wobble is ignored.
    package static let scrollCooldown = 0.15
    /// Pointer travel (pt) required to wake hover during the post-scroll cooldown.
    package static let scrollingThreshold = 6.0
    /// Pointer travel (pt) required to wake hover once scrolling has settled.
    package static let settledThreshold = 3.0

    package private(set) var hoveredID: String?
    package private(set) var isSuppressed = false

    private var pointerID: String?
    private var liveScrolling = false
    private var anchorX = 0.0
    private var anchorY = 0.0
    private var lastScrollTime = -Double.infinity

    package init() {}

    package mutating func setLiveScrolling(_ active: Bool, pointerX: Double, pointerY: Double, at now: Double) {
        liveScrolling = active
        if active {
            scrolled(pointerX: pointerX, pointerY: pointerY, at: now)
        } else {
            anchorX = pointerX
            anchorY = pointerY
        }
    }

    package mutating func scrolled(pointerX: Double, pointerY: Double, at now: Double) {
        isSuppressed = true
        anchorX = pointerX
        anchorY = pointerY
        lastScrollTime = now
        hoveredID = nil
    }

    package mutating func pointerEntered(_ id: String) {
        pointerID = id
        if !isSuppressed { hoveredID = id }
    }

    package mutating func pointerExited(_ id: String) {
        if pointerID == id { pointerID = nil }
        if hoveredID == id { hoveredID = nil }
    }

    package mutating func pointerMoved(x: Double, y: Double, at now: Double) {
        guard isSuppressed, !liveScrolling else { return }
        let distance = hypot(x - anchorX, y - anchorY)
        let threshold = (now - lastScrollTime) < Self.scrollCooldown
            ? Self.scrollingThreshold
            : Self.settledThreshold
        guard distance >= threshold else { return }
        isSuppressed = false
        hoveredID = pointerID
    }

    package mutating func reset() {
        hoveredID = nil
        pointerID = nil
        isSuppressed = false
        liveScrolling = false
        lastScrollTime = -Double.infinity
    }
}
