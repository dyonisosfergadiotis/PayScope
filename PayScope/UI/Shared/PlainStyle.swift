import SwiftUI

/// Plain look of version 2: system font and solid cards on the grouped
/// background, without tinted glass.
extension Color {
    static let payScopePage = Color(uiColor: .systemGroupedBackground)
    static let payScopeCard = Color(uiColor: .secondarySystemGroupedBackground)
    static let payScopeField = Color(uiColor: .tertiarySystemFill)
    static let payScopeLine = Color(uiColor: .separator)
}

extension View {
    /// System font in a custom size that follows the user's text size setting.
    func payScopeText(
        _ size: CGFloat,
        _ weight: Font.Weight = .regular,
        relativeTo textStyle: Font.TextStyle = .body
    ) -> some View {
        payScopeFont(size: size, weight: weight, design: .default, relativeTo: textStyle)
    }

    func payScopePlainCard(cornerRadius: CGFloat = 26, padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.payScopeCard, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// Solid round icon button, 44 points wide as every tap target.
    func payScopeRoundIcon(
        size: CGFloat = 44,
        fill: Color = .payScopeCard,
        foreground: Color = .primary
    ) -> some View {
        self.font(.system(size: 17, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .contentShape(Circle())
    }
}
