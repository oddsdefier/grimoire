import Foundation

/// The distance a keyboard scroll still has to travel. Each frame moves part of it, so the motion eases out.
public struct ScrollGlide: Sendable {
    /// The time to cover about two thirds of the distance.
    private static let settle = 0.07
    public private(set) var remaining = 0.0

    public init() {}

    public var isActive: Bool { remaining != 0 }

    /// Held keys add up. A change of direction drops the old distance, so the page turns at once.
    public mutating func add(_ distance: Double) {
        remaining = remaining * distance < 0 ? distance : remaining + distance
    }

    /// Returns the distance for this frame. The last half point moves in one step.
    public mutating func advance(by seconds: Double) -> Double {
        var move = remaining * (1 - exp(-max(0, seconds) / Self.settle))
        if abs(remaining - move) < 0.5 { move = remaining }
        remaining -= move
        return move
    }

    public mutating func stop() { remaining = 0 }
}
