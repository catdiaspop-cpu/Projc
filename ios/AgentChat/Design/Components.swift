import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Мелкие детали интерфейса: орб, чипы, пузыри, «печатает».
// ─────────────────────────────────────────────────────────────

// ── Анимированный орб ───────────────────────────────────────
//  Цельная сфера: без квадрата внутри, только мягкий свет,
//  стеклянный блик и знак по центру.
struct OrbView: View {
    var size: CGFloat = 96
    var tint: Color = Theme.accent
    @State private var spin = false
    @State private var float = false
    @State private var breathe = false

    var body: some View {
        ZStack {
            // внешнее свечение
            Circle()
                .fill(tint.opacity(0.5))
                .frame(width: size * 0.9, height: size * 0.9)
                .blur(radius: size * 0.28)
                .opacity(breathe ? 0.75 : 0.45)
                .animation(.easeInOut(duration: 4).repeatForever(autoreverses: true), value: breathe)

            // сам шар: тёмная сфера с подсветкой сверху
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(hex: 0x2A3B63),
                            Color(hex: 0x141C2E),
                            Color(hex: 0x080B12),
                        ],
                        center: .init(x: 0.32, y: 0.24),
                        startRadius: 1,
                        endRadius: size * 0.62
                    )
                )
                .frame(width: size * 0.82, height: size * 0.82)
                .overlay(
                    // блик
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.22), .clear],
                                startPoint: .topLeading,
                                endPoint: .center
                            )
                        )
                        .frame(width: size * 0.82, height: size * 0.82)
                        .mask(
                            Circle().frame(width: size * 0.82, height: size * 0.82)
                        )
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color(hex: 0x4B6BD6).opacity(0.55), Color(hex: 0x1A2338).opacity(0.2)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                        .frame(width: size * 0.82, height: size * 0.82)
                )

            // вращающееся кольцо-градиент по краю сферы
            Circle()
                .trim(from: 0, to: 0.55)
                .stroke(
                    AngularGradient(
                        colors: [
                            Color(hex: 0x7DD3FC).opacity(0.9),
                            Color(hex: 0x6E8BFF).opacity(0.7),
                            Color(hex: 0xA855F7).opacity(0.85),
                            Color(hex: 0x7DD3FC).opacity(0.0),
                        ],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: size * 0.035, lineCap: .round)
                )
                .frame(width: size * 0.84, height: size * 0.84)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 7).repeatForever(autoreverses: false), value: spin)

            // знак приложения
            SpeechMark()
                .fill(
                    LinearGradient(
                        colors: [Color(hex: 0xBFD0FF), .white],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: size * 0.3, height: size * 0.3)
                .shadow(color: tint.opacity(0.8), radius: size * 0.08)
        }
        .frame(width: size, height: size)
        .scaleEffect(breathe ? 1.03 : 0.99)
        .offset(y: float ? -4 : 4)
        .animation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true), value: float)
        .onAppear { spin = true; float = true; breathe = true }
        .drawingGroup()
    }
}

/// Пузырь с тремя точками — знак приложения, рисуется вектором.
struct SpeechMark: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.5, y: 0))
        p.addCurve(
            to: CGPoint(x: w, y: h * 0.42),
            control1: CGPoint(x: w * 0.22, y: 0),
            control2: CGPoint(x: w, y: h * 0.16)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.42, y: h),
            control1: CGPoint(x: w, y: h * 0.78),
            control2: CGPoint(x: w * 0.7, y: h)
        )
        p.addLine(to: CGPoint(x: w * 0.22, y: h * 0.82))
        p.addCurve(
            to: CGPoint(x: 0, y: h * 0.42),
            control1: CGPoint(x: w * 0.06, y: h * 0.74),
            control2: CGPoint(x: 0, y: h * 0.6)
        )
        p.addCurve(
            to: CGPoint(x: w * 0.5, y: 0),
            control1: CGPoint(x: 0, y: h * 0.16),
            control2: CGPoint(x: w * 0.22, y: 0)
        )
        p.closeSubpath()
        return p
    }
}

// ── Чип-подсказка ───────────────────────────────────────────
struct ChipView: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.textDim)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    Capsule().fill(Theme.panel)
                        .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
                )
        }
        .buttonStyle(.plain)
    }
}

// ── Пузырь сообщения ────────────────────────────────────────
struct MessageBubble: View {
    @EnvironmentObject private var store: AppStore
    let message: ChatMessage

    private var storeFontSize: CGFloat { store.settings.fontSize }
    var streaming: Bool = false
    var isLast: Bool = false
    var copied: Bool = false
    var showTime: Bool = false
    let onCopy: () -> Void
    var onRegenerate: () -> Void = {}

    var body: some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 6) {
            Group {
                if message.role == .user {
                    VStack(alignment: .leading, spacing: 8) {
                        if !message.attachments.isEmpty {
                            MessageAttachments(attachments: message.attachments)
                        }
                        if !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(message.text)
                                .font(.system(size: storeFontSize))
                                .foregroundStyle(.white)
                        }
                    }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.R.bubble, style: .continuous)
                                .fill(Theme.userBubble)
                        )
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 5)
                } else {
                    if message.isEmpty && streaming && message.steps.isEmpty {
                        TypingDots()
                            .padding(.vertical, 6)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            if !message.isEmpty {
                                RichText(text: message.text, isError: message.isError)
                            }
                            if message.isError && (AppStore.looksLikeModelIssue(message.text) || isLast) {
                                HStack(spacing: 8) {
                                    if AppStore.looksLikeModelIssue(message.text) {
                                        Button {
                                            store.switchToNextModel()
                                            onRegenerate()
                                        } label: {
                                            Label("Другая модель", systemImage: "arrow.triangle.swap")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .background(Capsule().fill(Theme.accent))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    Button {
                                        onRegenerate()
                                    } label: {
                                        Label("Заново", systemImage: "arrow.clockwise")
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.textDim)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(Capsule().fill(Theme.panelHigh))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.top, 2)
                            }
                        }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.R.bubble, style: .continuous)
                                    .fill(Theme.panel)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Theme.R.bubble, style: .continuous)
                                            .strokeBorder(
                                                message.isError ? Theme.rose.opacity(0.28) : Theme.strokeSoft,
                                                lineWidth: 1
                                            )
                                    )
                            )
                    }

                    // Плашка инструментов — отдельной карточкой под пузырём:
                    // в самом пузыре она сливалась с текстом и терялась.
                    if !message.steps.isEmpty {
                        AgentStepsView(steps: message.steps, live: streaming)
                            .frame(maxWidth: UIScreen.main.bounds.width * 0.86,
                                   alignment: .leading)
                            .padding(.top, 2)
                    }
                }
            }
            .frame(maxWidth: UIScreen.main.bounds.width * 0.86,
                   alignment: message.role == .user ? .trailing : .leading)

            if message.role == .assistant && !message.isEmpty && !streaming {
                // намеренно без подписей «копировать», «ещё раз» и имени модели:
                // они засоряли ленту. Действия — долгим нажатием на пузырь.
                HStack(spacing: 8) {
                    if store.settings.showTimestamps {
                        Text(Self.time.string(from: message.createdAt))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Theme.textMute)
                    }
                    if message.isDemo {
                        Text("демо")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textMute)
                    }
                }
                .padding(.leading, 6)
            }
        }
        .contextMenu {
            Button {
                onCopy()
            } label: { Label(copied ? "Скопировано" : "Копировать", systemImage: "doc.on.doc") }
            if isLast && !message.isError {
                Button {
                    onRegenerate()
                } label: { Label("Ответить заново", systemImage: "arrow.clockwise") }
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

// ── «Печатает» ──────────────────────────────────────────────
struct TypingDots: View {
    @State private var phase = 0
    private let timer = Timer.publish(every: 0.32, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { i in
                Circle()
                    .fill(phase == i ? Theme.accent : Theme.textMute)
                    .frame(width: 6, height: 6)
                    .scaleEffect(phase == i ? 1.25 : 1)
                    .animation(.easeInOut(duration: 0.2), value: phase)
            }
        }
        .onReceive(timer) { _ in phase = (phase + 1) % 3 }
    }
}

// ── Бейдж состояния ─────────────────────────────────────────
struct StatusDot: View {
    var on: Bool
    var body: some View {
        Circle()
            .fill(on ? Theme.mint : Theme.textMute)
            .frame(width: 7, height: 7)
            .overlay(
                Circle()
                    .stroke(on ? Theme.mint.opacity(0.35) : .clear, lineWidth: 4)
                    .blur(radius: 2)
            )
    }
}

// ── Плашка шагов агента ─────────────────────────────────────
/// Каждый вызов инструмента — отдельная строка с иконкой, путём, временем
/// и результатом. Сверху сводка, тап раскрывает. Плашку не прячем:
/// пользователь должен видеть, что агент реально сделал с файлами.
struct AgentStepsView: View {
    let steps: [AgentStep]
    /// шаги ещё добавляются — показываем «работаю»
    var live = false

    @State private var open = false

    private var collapsed: Bool { !open }
    private var hasError: Bool { steps.contains { $0.kind == .error } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.tap()
                withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) { open.toggle() }
            } label: {
                HStack(spacing: 9) {
                    leadingIcon
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Text(compact)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(hasError ? Theme.amber : Theme.textMute)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    Text("\(steps.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.textMute)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.textMute)
                        .rotationEffect(.degrees(collapsed ? 0 : 180))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !collapsed {
                VStack(spacing: 0) {
                    Divider().overlay(Theme.strokeSoft)
                    ForEach(steps) { step in
                        row(step)
                    }
                    if live {
                        HStack(spacing: 6) {
                            ProgressView().tint(Theme.accent2).scaleEffect(0.55)
                            Text("работаю…")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.textMute)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.bgSoft)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(hasError ? Theme.amber.opacity(0.3) : Theme.strokeSoft, lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private var leadingIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Theme.accent2.opacity(0.16))
                .frame(width: 24, height: 24)
            if live {
                ProgressView().tint(Theme.accent2).scaleEffect(0.5)
            } else {
                Image(systemName: hasError ? "exclamationmark.triangle.fill" : "wrench.and.screwdriver.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(hasError ? Theme.amber : Theme.accent2)
            }
        }
    }

    private func row(_ step: AgentStep) -> some View {
        HStack(alignment: .top, spacing: 9) {
            ZStack {
                Circle().fill(color(for: step.kind).opacity(0.14)).frame(width: 18, height: 18)
                Image(systemName: step.icon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(color(for: step.kind))
            }
            .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.target.isEmpty ? step.title : step.target)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(step.title) · \(step.result)")
                    .font(.system(size: 10))
                    .foregroundStyle(step.kind == .error ? Theme.rose : Theme.textMute)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Text(Self.clock.string(from: step.createdAt))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Theme.textMute.opacity(0.7))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private var counts: [String] {
        let kinds: [AgentStep.Kind] = [.write, .edit, .create, .read, .delete, .list]
        return kinds.compactMap { kind in
            let n = steps.filter { $0.kind == kind }.count
            guard n > 0 else { return nil }
            switch kind {
            case .write: return "создано \(n)"
            case .edit: return "правок \(n)"
            case .create: return "папок \(n)"
            case .read: return "прочитано \(n)"
            case .delete: return "удалено \(n)"
            case .list: return "просмотров \(n)"
            default: return nil
            }
        }
    }

    private var summary: String {
        if live && steps.isEmpty { return "готовлю вызов" }
        if live { return "работаю · " + (counts.isEmpty ? "шаг \(steps.count)" : counts.joined(separator: " · ")) }
        return counts.isEmpty ? "действия агента" : counts.joined(separator: " · ")
    }

    private var compact: String {
        if let error = steps.first(where: { $0.kind == .error }) {
            return "ошибка: \(error.result)"
        }
        return steps.last.map { "\($0.title) \($0.target)" } ?? ""
    }

    private func color(for kind: AgentStep.Kind) -> Color {
        switch kind {
        case .error, .delete: return Theme.rose
        case .write, .create: return Theme.mint
        case .edit: return Theme.accent
        case .run: return Theme.amber
        default: return Theme.textDim
        }
    }
}
