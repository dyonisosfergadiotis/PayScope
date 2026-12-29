import SwiftUI

/// Shared motion vocabulary. Springs are critically damped by default; when
/// "Reduce Motion" is on, movement is replaced by a short cross-fade.
enum PayScopeMotion {
    static let standard = Animation.spring(response: 0.36, dampingFraction: 1)
    static let quick = Animation.spring(response: 0.24, dampingFraction: 1)
    static let press = Animation.spring(response: 0.16, dampingFraction: 1)
    static let fade = Animation.easeInOut(duration: 0.2)

    static func standard(reduceMotion: Bool) -> Animation {
        reduceMotion ? fade : standard
    }

    static func quick(reduceMotion: Bool) -> Animation {
        reduceMotion ? fade : quick
    }

    /// Content that unfolds below its trigger.
    static func reveal(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }
}

/// Immediate press feedback that settles back once the finger lifts.
struct PayScopePressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var pressedScale: CGFloat = 0.96
    var pressedOpacity: Double = 0.85

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(PayScopeMotion.press, value: configuration.isPressed)
    }
}

private struct PayScopeContentTransition<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let transition: ContentTransition
    let value: Value

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .opacity : transition)
            .animation(PayScopeMotion.standard(reduceMotion: reduceMotion), value: value)
    }
}

private struct PayScopeScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat

    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, relativeTo textStyle: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: textStyle)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

extension View {
    func payScopeNumericTransition<Value: Equatable>(value: Value) -> some View {
        modifier(PayScopeContentTransition(transition: .numericText(), value: value))
    }

    func payScopeTextTransition<Value: Equatable>(value: Value) -> some View {
        modifier(PayScopeContentTransition(transition: .interpolate, value: value))
    }

    /// A custom point size that still follows the user's text size setting.
    func payScopeFont(
        size: CGFloat,
        weight: Font.Weight,
        design: Font.Design = .rounded,
        relativeTo textStyle: Font.TextStyle
    ) -> some View {
        modifier(PayScopeScaledFont(size: size, weight: weight, design: design, relativeTo: textStyle))
    }
}
