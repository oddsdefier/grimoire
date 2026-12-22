import Foundation

/// A position that follows a target with no bounce. A new target keeps the current speed, so held keys flow.
package struct SpringGlide: Sendable {
    /// A higher rate arrives sooner. One list row takes about 0.15 s.
    private static let rate = 36.0
    package private(set) var position: Double
    package private(set) var target: Double
    private var velocity = 0.0

    package init(at position: Double = 0) {
        self.position = position
        target = position
    }

    package var isActive: Bool { position != target }

    package mutating func aim(at target: Double) { self.target = target }

    /// Moves one frame. The last half point moves in one step.
    package mutating func advance(by seconds: Double) {
        let time = max(0, seconds)
        let offset = position - target
        let pull = velocity + Self.rate * offset
        let decay = exp(-Self.rate * time)
        let rest = (offset + pull * time) * decay
        velocity = (velocity - Self.rate * pull * time) * decay
        if abs(rest) < 0.5, abs(velocity) < 60 {
            self = SpringGlide(at: target)
        } else {
            position = target + rest
        }
    }
}
