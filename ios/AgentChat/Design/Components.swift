import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Мелкие детали интерфейса: орб, чипы, пузыри, «печатает».
// ─────────────────────────────────────────────────────────────

// ── Анимированный орб ───────────────────────────────────────
struct OrbView: View {
    var size: CGFloat = 96
    @State private var spin = false
    @State private var float = false

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.orbGradient)
                .frame(width: size, height: size)
                .blur(radius: size * 0.18)
                .opacity(0.75)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 9).repeatForever(autoreverses: false), value: spin)

            ZStack {
                RoundedRectangle(cornerRadius: size * 0.33, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: 0x1B2740), Color(hex: 0x0A0E16)],
                            center: .init(x: 0.3, y: 0.22),
                            startRadius: 2,
                            endRadius: size * 0.9
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.33, style: .continuous)
                            .strokeBorder(Color(hex: 0x24324A), lineWidth: 1)
                    )

                SpeechMark()
                    .fill(Theme.accentGradient)
                    .frame(width: size * 0.46, height: size * 0.46)
                    .shadow(color: Theme.accent.opacity(0.5), radius: size * 0.09)
            }
            .frame(width: size * 0.68, height: size * 0.68)
            .shadow(color: Theme.accent.opacity(0.45), radius: size * 0.22, y: size * 0.1)
            .offset(y: float ? -3 : 3)
            .animation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true), value: float)
        }
        .frame(width: size, height: size)
        .onAppear { spin = true; float = true }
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
    let message: ChatMessage
    var streaming: Bool = false
    var isLast: Bool = false
    var copied: Bool = false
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
                                .font(.system(size: 16))
                                .foregroundStyle(.white)
                        }
                    }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.R.bubble, style: .continuous)
                                .fill(Theme.userBubble)
                        )
                        .shadow(color: Theme.accent.opacity(0.25), radius: 14, y: 6)
                } else {
                    if message.isEmpty && streaming {
                        TypingDots()
                            .padding(.vertical, 6)
                    } else {
                        RichText(text: message.text, isError: message.isError)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.R.bubble, style: .continuous)
                                    .fill(Theme.panel.opacity(0.92))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Theme.R.bubble, style: .continuous)
                                            .strokeBorder(
                                                message.isError ? Theme.rose.opacity(0.35) : Theme.strokeSoft,
                                                lineWidth: 1
                                            )
                                    )
                            )
                    }
                }
            }
            .frame(maxWidth: UIScreen.main.bounds.width * 0.86,
                   alignment: message.role == .user ? .trailing : .leading)

            if message.role == .assistant && !message.isEmpty && !streaming {
                HStack(spacing: 14) {
                    Button(action: onCopy) {
                        Label(copied ? "скопировано" : "копировать",
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 12))
                            .foregroundStyle(copied ? Theme.mint : Theme.textMute)
                    }
                    .buttonStyle(.plain)
                    if isLast && !message.isError {
                        Button(action: onRegenerate) {
                            Label("ещё раз", systemImage: "arrow.clockwise")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textMute)
                        }
                        .buttonStyle(.plain)
                    }
                    if message.isDemo {
                        Text("демо · без сети")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMute)
                    } else if let model = message.model {
                        Text(model)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textMute)
                    }
                }
                .padding(.leading, 6)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }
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
