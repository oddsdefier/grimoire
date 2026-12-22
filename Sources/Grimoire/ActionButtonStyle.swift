#if os(macOS)
import Combine
import SwiftUI

/// A 32 pt button that takes clicks in a 40 pt area. Keep 8 pt between buttons so areas never overlap.
struct ActionButtonStyle: PrimitiveButtonStyle {
    /// `quiet` is an icon with no fill until the pointer is over it.
    enum Kind { case primary, secondary, icon, quiet }

    fileprivate static let hitMargin: CGFloat = 4
    private let kind: Kind

    init(_ kind: Kind = .secondary) { self.kind = kind }

    func makeBody(configuration: Configuration) -> some View {
        // SwiftUI limits clicks to the button frame, so the frame grows and the layout size does not.
        Button(configuration)
            .buttonStyle(ActionButtonFace(kind: kind))
            .padding(-Self.hitMargin)
    }
}

private struct ActionButtonFace: ButtonStyle {
    let kind: ActionButtonStyle.Kind

    func makeBody(configuration: Configuration) -> some View {
        ActionButtonBody(kind: kind, configuration: configuration)
    }
}

@MainActor
private final class HoverState: ObservableObject {
    @Published var inside = false
}

private struct ActionButtonBody: View {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var hover = HoverState()
    let kind: ActionButtonStyle.Kind
    let configuration: ButtonStyleConfiguration

    private var iconOnly: Bool { kind == .icon || kind == .quiet }
    private var hovered: Bool { hover.inside && enabled }

    private var fill: Color {
        switch kind {
        // The selection colour keeps white text readable. The plain accent colour does not.
        case .primary: Color(nsColor: .selectedContentBackgroundColor)
        case .secondary, .icon: Color.primary.opacity(hovered ? 0.15 : 0.08)
        case .quiet: Color.primary.opacity(hovered ? 0.1 : 0)
        }
    }

    private var foreground: Color {
        if kind == .primary { return Color(nsColor: .alternateSelectedControlTextColor) }
        return configuration.role == .destructive ? .red : .primary
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.uiButton)
            .labelStyle(ActionLabelStyle(iconOnly: iconOnly))
            .lineLimit(1)
            .padding(.horizontal, iconOnly ? 0 : 14)
            .frame(minWidth: iconOnly ? 32 : 72, minHeight: 32)
            .fixedSize()
            .foregroundStyle(foreground)
            .background {
                shape.fill(fill)
                    .overlay { shape.fill(Color.white.opacity(kind == .primary && hovered ? 0.12 : 0)) }
            }
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Color.primary.opacity(0.5), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(.focusEffect, shape)
            .padding(ActionButtonStyle.hitMargin)
            .contentShape(.interaction, Rectangle())
            .onHover { hover.inside = $0 }
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            // Press feedback: felt, not seen. Reduced motion keeps the dim, drops the scale.
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(Self.press, value: configuration.isPressed)
            .animation(Self.press, value: hovered)
    }

    /// Ease-out quad, 150 ms: responds at once, settles gently.
    private static let press = Animation.timingCurve(0.25, 0.46, 0.45, 0.94, duration: 0.15)

    private struct ActionLabelStyle: LabelStyle {
        let iconOnly: Bool

        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) {
                configuration.icon.frame(width: 16, height: 16)
                    // An icon looks lighter than text, so its side needs 2 pt less padding.
                    .padding(.leading, iconOnly ? 0 : -2)
                if !iconOnly { configuration.title }
            }
        }
    }
}
#endif
