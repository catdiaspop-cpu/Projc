import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Мелкие детали интерфейса: орб, чипы, пузыри, «печатает».
// ─────────────────────────────────────────────────────────────

// ── Искра приложения ────────────────────────────────────────
/// Четырёхлучевая звезда: тот самый знак из Gemini, но со своим градиентом.
struct SparkShape: Shape {
    /// 0 — мягкие лепестки, 1 — острые иглы
    var sharpness: CGFloat = 0.62

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let cx = w / 2, cy = h / 2
        let pinch = (1 - sharpness) * 0.5

        var p = Path()
        p.move(to: CGPoint(x: cx, y: 0))
        // вправо вниз, потом вправо вверх — четыре лепестка
        p.addQuadCurve(to: CGPoint(x: w, y: cy),
                       control: CGPoint(x: cx + w * pinch, y: cy - h * pinch))
        p.addQuadCurve(to: CGPoint(x: cx, y: h),
                       control: CGPoint(x: cx + w * pinch, y: cy + h * pinch))
        p.addQuadCurve(to: CGPoint(x: 0, y: cy),
                       control: CGPoint(x: cx - w * pinch, y: cy + h * pinch))
        p.addQuadCurve(to: CGPoint(x: cx, y: 0),
                       control: CGPoint(x: cx - w * pinch, y: cy - h * pinch))
        p.closeSubpath()
        return p
    }
}

/// Знак приложения: искра с цветным градиентом и мягким свечением.
struct OrbView: View {
    var size: CGFloat = 96
    var tint: Color = Theme.accent
    @State private var breathe = false

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.28))
                .frame(width: size * 0.95, height: size * 0.95)
                .blur(radius: size * 0.3)
                .opacity(breathe ? 0.9 : 0.5)

            SparkShape()
                .fill(Theme.sparkGradient)
                .frame(width: size * 0.62, height: size * 0.62)
                .shadow(color: tint.opacity(0.5), radius: size * 0.12)
        }
        .frame(width: size, height: size)
        .scaleEffect(breathe ? 1.06 : 0.96)
        .animation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true), value: breathe)
        .onAppear { breathe = true }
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
                        .overlay(Capsule().strokeBorder(Theme.strokeSoft, lineWidth: 1))
                )
        }
        .buttonStyle(PressableStyle())
    }
}

// ── Блок «думает» ───────────────────────────────────────────
/// Как «Thought for 3 s» в Gemini: полоска с вращающимися точками,
/// а внутри — рассуждения модели, если шлюз их прислал.
struct ThinkBlock: View {
    var text: String = ""
    var seconds: Int = 0
    var live: Bool = false

    @State private var open = false

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard hasText else { return }
                Haptics.tap()
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { open.toggle() }
            } label: {
                HStack(spacing: 7) {
                    if live {
                        Image(systemName: "brain")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.textMute)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "brain")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.textMute)
                            .frame(width: 16, height: 16)
                    }
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textMute)
                    if hasText {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(Theme.textMute.opacity(0.8))
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open && hasText {
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textDim)
                    .lineSpacing(2)
                    .padding(.top, 6)
                    .padding(.leading, 1)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.panel.opacity(0.65))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                )
        )
    }

    private var title: String {
        if live { return "думает…" }
        if seconds > 0 { return "думал \(seconds) с" }
        return "размышления"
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
                        // Никаких точек здесь: индикатор один на всю ленту
                        // (см. ProgressRow в ChatScreen), иначе их было три штуки.
                        EmptyView()
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            if !message.thinking.isEmpty || message.thinkSeconds > 0 || (streaming && message.isEmpty) {
                                ThinkBlock(
                                    text: message.thinking,
                                    seconds: message.thinkSeconds,
                                    live: streaming && message.isEmpty
                                )
                            }
                            if !message.isEmpty {
                                RichText(text: message.text, isError: message.isError)
                                    .transition(.opacity)
                            } else if streaming && !message.progress.isEmpty {
                                // рабочий текст агента: видно, что он делает,
                                // пока итог ещё не готов
                                Text(message.progress)
                                    .font(.system(size: storeFontSize))
                                    .foregroundStyle(Theme.textDim)
                                    .transition(.opacity)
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
    /// Три белые точки вращаются треугольником — «модель думает».
    var size: CGFloat = 4
    var dot: Color = .white

    @State private var spin = false
    @State private var pulse = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(dot)
                    .frame(width: size, height: size)
                    .offset(y: -size * 0.95)
                    .rotationEffect(.degrees(Double(i) * 120))
                    .opacity(pulse ? 1 : 0.55)
                    .scaleEffect(pulse ? 1 : 0.85)
            }
        }
        .frame(width: size * 3, height: size * 3)
        .rotationEffect(.degrees(spin ? 360 : 0))
        .animation(.linear(duration: 1.6).repeatForever(autoreverses: false), value: spin)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        .onAppear { spin = true; pulse = true }
    }
}

/// Точки в строку — для плашек «работаю…», где треугольник слишком крупный.
struct MiniDots: View {
    @State private var on = false
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Theme.textDim)
                    .frame(width: 3.5, height: 3.5)
                    .opacity(on ? 1 : 0.35)
                    .animation(
                        .easeInOut(duration: 0.5).repeatForever().delay(Double(i) * 0.15),
                        value: on
                    )
            }
        }
        .onAppear { on = true }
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
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .top)),
                                removal: .opacity
                            ))
                    }
                    if live {
                        HStack(spacing: 6) {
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
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.accent2)
                    .opacity(0.8)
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
        let kinds: [AgentStep.Kind] = [.write, .edit, .create, .read, .delete, .list,
                                       .search, .stats, .python, .delegate, .custom]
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
            case .python: return "python \(n)"
            case .delegate: return "суб-агент \(n)"
            case .custom: return "свой инструмент \(n)"
            case .web: return "веб-поиск \(n)"
            case .fetch: return "страниц \(n)"
            case .shell: return "команд \(n)"
            case .js: return "js \(n)"
            case .github: return "github \(n)"
            case .search: return "поиск \(n)"
            case .stats: return "статистика \(n)"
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
        case .edit, .search: return Theme.accent
        case .run, .stats, .python: return Theme.amber
        case .delegate, .custom: return Theme.accent2
        case .web, .fetch: return Theme.mint
        case .shell, .js: return Theme.amber
        case .github: return Theme.accent
        default: return Theme.textDim
        }
    }
}
