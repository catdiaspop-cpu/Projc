import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Дизайн-система. Всё, что касается цвета, шрифта, отступов
//  и материалов, живёт здесь — чтобы экраны оставались тонкими.
// ─────────────────────────────────────────────────────────────

enum Theme {

    // ── Цвета ────────────────────────────────────────────────
    static let bg        = Color(hex: 0x06080C)
    static let bgSoft    = Color(hex: 0x0B0F16)
    static let panel     = Color(hex: 0x111823)
    static let panelHigh = Color(hex: 0x17202E)
    static let stroke    = Color(hex: 0x1E2937)
    static let strokeSoft = Color(hex: 0x16202C)

    static let text      = Color(hex: 0xE9EFF7)
    static let textDim   = Color(hex: 0x93A1B3)
    static let textMute  = Color(hex: 0x5F6B7C)

    static let accent    = Color(hex: 0x6E8BFF)
    static let accent2   = Color(hex: 0xA855F7)
    static let mint      = Color(hex: 0x4ADE80)
    static let amber     = Color(hex: 0xFBBF24)
    static let rose      = Color(hex: 0xFB7185)

    static let accentGradient = LinearGradient(
        colors: [Color(hex: 0x5B8CFF), Color(hex: 0xA855F7)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    static let userBubble = LinearGradient(
        colors: [Color(hex: 0x3E66D6), Color(hex: 0x7A4BE0)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    static let orbGradient = AngularGradient(
        colors: [
            Color(hex: 0x7DD3FC, opacity: 0.0),
            Color(hex: 0x7DD3FC, opacity: 0.7),
            Color(hex: 0xA855F7, opacity: 0.8),
            Color(hex: 0xA855F7, opacity: 0.0),
        ],
        center: .center
    )

    // ── Метрики ──────────────────────────────────────────────
    enum R {
        static let bubble: CGFloat = 20
        static let card: CGFloat = 22
        static let chip: CGFloat = 18
        static let field: CGFloat = 16
    }

    enum S {
        static let hair: CGFloat = 1
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }
}

// ── Хекс → Color ─────────────────────────────────────────────
extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

// ── Стеклянная карточка ──────────────────────────────────────
struct GlassCard<Content: View>: View {
    var radius: CGFloat = Theme.R.card
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(Theme.panel.opacity(0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Theme.stroke.opacity(0.9), lineWidth: Theme.S.hair)
                    )
            )
    }
}

// ── Кнопка с градиентом ──────────────────────────────────────
struct PrimaryButtonStyle: ButtonStyle {
    var enabled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.accentGradient)
                    .opacity(enabled ? 1 : 0.35)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: Theme.accent.opacity(enabled ? 0.35 : 0), radius: 18, y: 8)
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// ── Вторичная кнопка ─────────────────────────────────────────
struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.panel)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.stroke, lineWidth: 1)
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// ── Поле ввода в стиле приложения ────────────────────────────
struct FieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 16))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                    .fill(Color(hex: 0x0A0E15))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                            .strokeBorder(Theme.stroke, lineWidth: 1)
                    )
            )
    }
}

extension View {
    func field() -> some View { modifier(FieldStyle()) }

    /// Мягкая тень для «парящих» элементов
    func floatShadow(_ color: Color = .black, radius: CGFloat = 24, y: CGFloat = 10) -> some View {
        shadow(color: color.opacity(0.45), radius: radius, x: 0, y: y)
    }
}
