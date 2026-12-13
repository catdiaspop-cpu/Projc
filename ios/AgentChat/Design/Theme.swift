import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Дизайн-система. Всё, что касается цвета, шрифта, отступов
//  и материалов, живёт здесь — чтобы экраны оставались тонкими.
// ─────────────────────────────────────────────────────────────

enum Theme {

    // ── Цвета ────────────────────────────────────────────────
    // Матовый графит: чуть светлее и теплее чёрного, без «стеклянного» блеска.
    static let bg        = Color(hex: 0x0C0E12)
    static let bgSoft    = Color(hex: 0x121519)
    static let panel     = Color(hex: 0x171B21)
    static let panelHigh = Color(hex: 0x1E232B)
    static let stroke    = Color(hex: 0x272D36)
    static let strokeSoft = Color(hex: 0x1D222A)

    static let text      = Color(hex: 0xEDF0F4)
    static let textDim   = Color(hex: 0x9BA5B4)
    static let textMute  = Color(hex: 0x6B7480)

    static let accent    = Color(hex: 0x7C8CF8)
    static let accent2   = Color(hex: 0xB07CF5)
    static let mint      = Color(hex: 0x5AD392)
    static let amber     = Color(hex: 0xE8B44A)
    static let rose      = Color(hex: 0xF0737F)

    static let accentGradient = LinearGradient(
        colors: [Color(hex: 0x5B8CFF), Color(hex: 0xA855F7)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    /// Пузырь пользователя: плотный, но без «неона».
    static let userBubble = LinearGradient(
        colors: [Color(hex: 0x3B4B8F), Color(hex: 0x4E3D82)],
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


// ── Иконки интерфейса ────────────────────────────────────────
/// Один источник имён SF Symbols: чтобы кнопки выглядели единообразно
/// и не расползались по экранам случайными значками.
enum Icons {
    static let chats      = "square.stack.3d.up"
    static let newChat    = "square.and.pencil"
    static let agent      = "sparkles"
    static let folder     = "folder.fill"
    static let preview    = "play.rectangle.fill"
    static let settings   = "slider.horizontal.3"
    static let model      = "cpu"
    static let attach     = "paperclip"
    static let camera     = "photo.on.rectangle.angled"
    static let send       = "arrow.up.circle.fill"
    static let stop       = "stop.circle.fill"
    static let copy       = "doc.on.doc"
    static let retry      = "arrow.clockwise"
    static let tokens     = "chart.bar.fill"
    static let error      = "exclamationmark.triangle.fill"
    static let ok         = "checkmark.circle.fill"
    static let close      = "xmark"
    static let back       = "chevron.left"
    static let more       = "ellipsis"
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
                    .fill(Theme.panel)
                    .overlay(
                        // тонкий верхний блик: матовая поверхность, а не стекло
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.04), .clear],
                                    startPoint: .top, endPoint: .center
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Theme.stroke, lineWidth: Theme.S.hair)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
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
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.accent)
                    .opacity(enabled ? 1 : 0.3)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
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
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Theme.panel)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Theme.stroke, lineWidth: 1)
                    )
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.99 : 1)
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
                    .fill(Theme.bgSoft)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                            .strokeBorder(Theme.strokeSoft, lineWidth: 1)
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
