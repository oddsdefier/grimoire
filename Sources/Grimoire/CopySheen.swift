#if os(macOS)
import SwiftUI

/// A soft light that crosses a surface one time after a copy.
/// It starts and ends outside the surface, so it never pops in or out.
struct CopySheen: View {
    /// Each new value plays the light again.
    let trigger: Int
    /// False hides the light at once, for example when the highlight moves.
    let active: Bool
    let light: Color
    /// The peak opacity of the light on the surface. Large surfaces need less.
    let strength: Double
    var cornerRadius: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { [active, light, strength, cornerRadius, reduceMotion] proxy in
            let size = proxy.size
            Color.clear.keyframeAnimator(initialValue: 1.0, trigger: trigger) { view, progress in
                view.overlay {
                    if active, progress > 0, progress < 1 {
                        SheenLight(progress: progress, size: size, light: light, strength: strength,
                                   cornerRadius: cornerRadius, travels: !reduceMotion)
                    }
                }
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 0.65, timingCurve: .easeInOut)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One frame of the light.
private struct SheenLight: View {
    let progress: Double
    let size: CGSize
    let light: Color
    let strength: Double
    let cornerRadius: CGFloat
    let travels: Bool

    nonisolated init(progress: Double, size: CGSize, light: Color, strength: Double, cornerRadius: CGFloat, travels: Bool) {
        self.progress = progress
        self.size = size
        self.light = light
        self.strength = strength
        self.cornerRadius = cornerRadius
        self.travels = travels
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(band(width: 1))
                .opacity(strength)
            // The edges catch the light early and hold it longer, like a bevel.
            shape.strokeBorder(band(width: 1.6), lineWidth: 1)
                .opacity(min(1, strength * 3))
        }
        .opacity(min(1, progress / 0.2, (1 - progress) / 0.2))
    }

    /// A band that leans like a slash. Its width follows the surface, so all sizes look equally soft.
    private func band(width: Double) -> AnyShapeStyle {
        // Reduce Motion keeps the fade and drops the travel.
        guard travels, size.width > 0, size.height > 0 else { return AnyShapeStyle(light.opacity(0.6)) }
        let slant = 0.5
        let length = (1 + slant * slant).squareRoot()
        let span = (size.width + size.height * slant) / length
        let widest = max(48, span * 0.22) * 1.6
        let reach = max(48, span * 0.22) * width
        let center = -widest + (span + 2 * widest) * progress
        func point(_ distance: Double) -> UnitPoint {
            UnitPoint(x: distance / length / size.width, y: distance * slant / length / size.height)
        }
        return AnyShapeStyle(LinearGradient(stops: stops, startPoint: point(center - reach), endPoint: point(center + reach)))
    }

    /// A bell curve, so the band has no hard edge.
    private var stops: [Gradient.Stop] {
        (0...12).map { step in
            let place = Double(step) / 12
            let offset = (place - 0.5) * 2
            let bell = (exp(-5 * offset * offset) - exp(-5)) / (1 - exp(-5))
            return .init(color: light.opacity(bell), location: place)
        }
    }
}
#endif
