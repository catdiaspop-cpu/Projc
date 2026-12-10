import SwiftUI

struct ChatScreen: View {
    @EnvironmentObject private var store: AppStore
    @State private var draft = ""
    @State private var copiedID: UUID?
    @FocusState private var inputFocused: Bool

    let onSettings: () -> Void
    let onChats: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            TopBar(onChats: onChats, onSettings: onSettings)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if store.messages.isEmpty {
                            HeroBlock(onSuggestion: send)
                                .padding(.top, 12)
                        } else {
                            ForEach(store.messages) { message in
                                MessageBubble(
                                    message: message,
                                    streaming: store.isStreaming && message.id == store.messages.last?.id,
                                    isLast: message.id == store.messages.last?.id && !store.isStreaming,
                                    copied: copiedID == message.id,
                                    onCopy: { copy(message) },
                                    onRegenerate: { store.regenerate() }
                                )
                                .id(message.id)
                            }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: store.messages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.22)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: store.messages.last?.text) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }

            Composer(draft: $draft, focused: $inputFocused, onSend: send, onStop: store.stop)
        }
        // тост живёт под шапкой, а не поверх неё
        .overlay(alignment: .top) {
            if let error = store.errorText {
                ErrorToast(
                    text: error,
                    canRetry: store.lastFailedPrompt != nil,
                    onRetry: { store.retryLast() },
                    onClose: { store.errorText = nil }
                )
                .padding(.top, 52)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: store.errorText)
        .task(id: store.errorText) {
            // тост сам уходит, чтобы не заслонять чат
            guard store.errorText != nil else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { store.errorText = nil }
        }
        // свайп от левого края открывает список чатов
        .simultaneousGesture(
            DragGesture(minimumDistance: 18)
                .onEnded { value in
                    if value.startLocation.x < 28, value.translation.width > 60 {
                        Haptics.tap()
                        onChats()
                    }
                }
        )
    }

    private func copy(_ message: ChatMessage) {
        UIPasteboard.general.string = message.text
        Haptics.tap()
        withAnimation(.easeOut(duration: 0.15)) { copiedID = message.id }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if copiedID == message.id { withAnimation { copiedID = nil } }
        }
    }

    private func send(_ text: String) {
        store.send(text)
        draft = ""
        inputFocused = false
    }
}

// ── Шапка ───────────────────────────────────────────────────
struct TopBar: View {
    @EnvironmentObject private var store: AppStore
    let onChats: () -> Void
    let onSettings: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onChats) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.panel.opacity(0.7)))
            }
            Spacer(minLength: 0)

            Button(action: onSettings) {
                HStack(spacing: 7) {
                    StatusDot(on: store.settings.isConfigured || store.demoMode)
                    Text(store.settings.model)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.textMute)
                }
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(
                    Capsule().fill(Theme.panel.opacity(0.85))
                        .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
                )
            }

            Spacer(minLength: 0)
            Button(action: { _ = store.newChat() }) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.panel.opacity(0.7)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }
}

// ── Стартовый экран ─────────────────────────────────────────
struct HeroBlock: View {
    let onSuggestion: (String) -> Void
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            OrbView(size: 104)
                .padding(.top, 16)
                .padding(.bottom, 14)

            Text(store.settings.isConfigured || store.demoMode ? "Чем помочь?" : "Привет")
                .font(.system(size: 27, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.text)

            Text(store.settings.isConfigured || store.demoMode
                 ? "Спроси что угодно"
                 : "Пока это демонстрация интерфейса.\nПодключи мост в настройках — и ответы станут настоящими.")
                .font(.system(size: 14))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textDim)
                .padding(.top, 6)
                .padding(.horizontal, 24)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Demo.suggestions, id: \.0) { title, prompt in
                        ChipView(title: title) { onSuggestion(prompt) }
                    }
                }
                .padding(.horizontal, 4)
            }
            .padding(.top, 20)

            if !store.settings.isConfigured {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 11))
                    Text("ключ хранится в Keychain устройства")
                        .font(.system(size: 11))
                }
                .foregroundStyle(Theme.textMute)
                .padding(.top, 18)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// ── Поле ввода ──────────────────────────────────────────────
struct Composer: View {
    @EnvironmentObject private var store: AppStore
    @Binding var draft: String
    var focused: FocusState<Bool>.Binding
    let onSend: (String) -> Void
    let onStop: () -> Void

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !store.isStreaming
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Спроси что-нибудь…", text: $draft, axis: .vertical)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1...5)
                    .focused(focused)
                    .padding(.vertical, 9)
                    .padding(.leading, 4)
                    .submitLabel(.send)
                    .onSubmit {
                        guard canSend else { return }
                        onSend(draft)
                    }

                if store.isStreaming {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Theme.panelHigh))
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                } else {
                    Button {
                        onSend(draft)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(
                                Circle().fill(Theme.accentGradient)
                                    .opacity(canSend ? 1 : 0.3)
                            )
                            .shadow(color: Theme.accent.opacity(canSend ? 0.45 : 0), radius: 12, y: 4)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 5)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Theme.panel.opacity(0.75))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(
                                focused.wrappedValue ? Theme.accent.opacity(0.5) : Theme.stroke,
                                lineWidth: 1
                            )
                    )
            )
            .animation(.easeOut(duration: 0.18), value: focused.wrappedValue)
            .animation(.spring(response: 0.28, dampingFraction: 0.8), value: store.isStreaming)

            HStack(spacing: 5) {
                Image(systemName: store.settings.isConfigured ? "lock.fill" : "sparkles")
                    .font(.system(size: 9))
                Text(store.settings.isConfigured
                     ? "ключ на устройстве, запросы идут напрямую в шлюз"
                     : "демо-режим: ответы генерируются на устройстве")
                    .font(.system(size: 10.5))
            }
            .foregroundStyle(Theme.textMute)
            .padding(.top, 6)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

// ── Тост об ошибке ──────────────────────────────────────────
struct ErrorToast: View {
    let text: String
    var canRetry: Bool = false
    var onRetry: () -> Void = {}
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Theme.amber)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
            Spacer(minLength: 0)

            if canRetry {
                Button(action: onRetry) {
                    Text("повторить")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.textMute)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            Capsule().fill(Theme.panelHigh)
                .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
        )
        .padding(.horizontal, 16)
        .floatShadow()
    }
}
