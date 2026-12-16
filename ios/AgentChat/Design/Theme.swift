import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Дизайн-система. Всё, что касается цвета, шрифта, отступов
//  и материалов, живёт здесь — чтобы экраны оставались тонкими.
// ─────────────────────────────────────────────────────────────

enum Theme {

    // ── Цвета ────────────────────────────────────────────────
    // Собственная идентичность: глубокий графит + «вольтовый» лайм.
    // Не копируем ни Gemini, ни ChatGPT — тёмная рабочая поверхность,
    // один яркий сигнальный цвет, тёплый текст.
    static let bg        = Color(hex: 0x070807)
    static let bgSoft    = Color(hex: 0x0D0E0B)
    static let panel     = Color(hex: 0x141511)
    static let panelHigh = Color(hex: 0x1E201A)
    static let stroke    = Color(hex: 0x2E3026)
    static let strokeSoft = Color(hex: 0x22241D)

    static let text      = Color(hex: 0xF3F5F8)
    static let textDim   = Color(hex: 0xA8B0BC)
    static let textMute  = Color(hex: 0x6E7683)

    /// Акцент — сигнальный вольт: виден на графите с любого расстояния.
    static let accent    = Color(hex: 0xC8F04B)
    static let accent2   = Color(hex: 0x57D9C5)
    static let mint      = Color(hex: 0x5AD392)
    static let amber     = Color(hex: 0xE8B44A)
    static let rose      = Color(hex: 0xF0737F)

    /// Тёплое свечение снизу — подпись фона, а не чужая тема.
    static let glow      = Color(hex: 0x3A4A12)
    static let glowSoft  = Color(hex: 0x24300C)

    static let accentGradient = LinearGradient(
        colors: [Color(hex: 0xC8F04B), Color(hex: 0x57D9C5)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    /// Пузырь пользователя: тёмная олива — свой цвет, не синий чужой.
    static let userBubble = LinearGradient(
        colors: [Color(hex: 0x2E3A16), Color(hex: 0x232C11)],
        startPoint: .top, endPoint: .bottom
    )

    /// Искра бренда: вольт → бирюза → тёплый янтарь.
    static let sparkGradient = LinearGradient(
        colors: [Color(hex: 0xC8F04B), Color(hex: 0x57D9C5), Color(hex: 0xF7C873)],
        startPoint: .topTrailing, endPoint: .bottomLeading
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
            .foregroundStyle(Color(hex: 0x131603))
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


// ── Фон приложения ──────────────────────────────────────────
/// Почти чёрный верх и мягкое вольтовое свечение снизу.
struct AppBackground: View {
    var glow: Color = Theme.glow

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Theme.bg

                LinearGradient(
                    colors: [.clear, glow.opacity(0.30), glow.opacity(0.55)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: geo.size.height * 0.48)
                .blur(radius: 60)
                .offset(y: geo.size.height * 0.06)

                Circle()
                    .fill(glow.opacity(0.35))
                    .frame(width: geo.size.width * 1.1, height: geo.size.width * 0.7)
                    .blur(radius: 130)
                    .offset(y: geo.size.height * 0.12)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}


// ── Отклик на нажатие ───────────────────────────────────────
/// Мягкое «продавливание» карточек и капсул: интерфейс кажется живым.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// ── Появление сообщения ─────────────────────────────────────
/// Каждый новый пузырь всплывает снизу и проявляется — без «прыжков» ленты.
struct RiseIn: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 12)
            .onAppear {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { shown = true }
            }
    }
}

extension View {
    func riseIn() -> some View { modifier(RiseIn()) }
}
