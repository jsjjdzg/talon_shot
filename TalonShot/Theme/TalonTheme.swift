import SwiftUI

enum TalonTheme {
    static let brand = Color(red: 0.055, green: 0.647, blue: 0.914) // Sky Cyan #0EA5E9
    static let brandDeep = Color(red: 0.035, green: 0.435, blue: 0.725)
    static let accentGreen = Color(red: 0.063, green: 0.725, blue: 0.506) // Emerald
    static let accentAmber = Color(red: 0.961, green: 0.620, blue: 0.043)
    static let accentRed = Color(red: 0.937, green: 0.267, blue: 0.267)
    static let accentPurple = Color(red: 0.545, green: 0.361, blue: 0.965)

    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let elevated = Color(uiColor: .tertiarySystemGroupedBackground)
    static let text = Color(uiColor: .label)
    static let muted = Color(uiColor: .secondaryLabel)
    static let separator = Color(uiColor: .separator)

    static let brandGradient = LinearGradient(
        colors: [
            Color(red: 0.055, green: 0.647, blue: 0.914),
            Color(red: 0.145, green: 0.388, blue: 0.922)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

struct TalonCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(TalonTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(TalonTheme.separator.opacity(0.28), lineWidth: 0.6)
            )
    }
}

struct TalonBadge: View {
    let text: String
    var color: Color = TalonTheme.brand

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundStyle(color)
    }
}
