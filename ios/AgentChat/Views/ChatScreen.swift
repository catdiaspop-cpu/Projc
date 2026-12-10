import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ChatScreen: View {
    @EnvironmentObject private var store: AppStore
    @State private var draft = ""
    @State private var copiedID: UUID?
    @State private var pending: [PendingAttachment] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var notice: String?
    @FocusState private var inputFocused: Bool

    let onSettings: () -> Void
    let onChats: () -> Void
    var onCloud: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            TopBar(onChats: onChats, onSettings: onSettings, onCloud: onCloud)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: store.settings.compactMode ? 8 : 14) {
                        if store.messages.isEmpty {
                            HeroBlock(onSuggestion: send, onSuggestionCloud: onCloud)
                                .padding(.top, 12)
                        } else {
                            ForEach(store.messages) { message in
                                MessageBubble(
                                    message: message,
                                    streaming: store.isStreaming && message.id == store.messages.last?.id,
                                    isLast: message.id == store.messages.last?.id && !store.isStreaming,
                                    copied: copiedID == message.id,
                                    onCopy: { copy(message) },
                                    onRegenerate: { store.regenerate() },
                                    showTime: store.settings.showTimestamps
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

            Composer(
                draft: $draft,
                focused: $inputFocused,
                pending: pending,
                onRemove: { item in
                    withAnimation { pending.removeAll { $0.id == item.id } }
                    AttachmentStore.delete(item.attachment)
                },
                onAddPhoto: { showPhotos = true },
                onAddFile: { showFiles = true },
                onSend: send,
                onStop: store.stop
            )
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
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 6, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            loadPhotos(items)
        }
        .fileImporter(
            isPresented: $showFiles,
            allowedContentTypes: [.plainText, .text, .sourceCode, .json, .commaSeparatedText,
                                  .spreadsheet, .html, .xml, .yaml, .image, .pdf, .data],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): loadFiles(urls)
            case .failure(let error): notice = "Файл не выбран: \(error.localizedDescription)"
            }
        }
        .overlay(alignment: .bottom) {
            if let notice {
                Text(notice)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Capsule().fill(Theme.panelHigh)
                            .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
                    )
                    .padding(.horizontal, 20)
                    .padding(.bottom, 96)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .onAppear {
                        Task {
                            try? await Task.sleep(nanoseconds: 3_200_000_000)
                            withAnimation { self.notice = nil }
                        }
                    }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: store.errorText)
        .animation(.easeOut(duration: 0.2), value: notice)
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
        let files = pending.map(\.attachment)
        store.send(text, attachments: files)
        pending.removeAll()
        draft = ""
        inputFocused = false
    }

    // ── Вложения ────────────────────────────────────────────
    private func loadPhotos(_ items: [PhotosPickerItem]) {
        Task {
            var added: [PendingAttachment] = []
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data),
                      let compressed = AttachmentStore.compress(image),
                      let saved = AttachmentStore.save(data: compressed,
                                                      name: "фото-\(added.count + 1).jpg",
                                                      mime: "image/jpeg",
                                                      kind: .image)
                else { continue }
                added.append(PendingAttachment(attachment: saved, thumbnail: UIImage(data: compressed)))
            }
            await MainActor.run {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    pending.append(contentsOf: added)
                }
                photoItems = []
                if added.isEmpty { notice = "Не удалось прочитать выбранное фото" }
            }
        }
    }

    private func loadFiles(_ results: [URL]) {
        for url in results {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }

            let name = url.lastPathComponent
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"

            // картинки из «Файлов» тоже считаем картинками
            if let image = UIImage(data: data), let compressed = AttachmentStore.compress(image),
               let saved = AttachmentStore.save(data: compressed, name: name, mime: "image/jpeg", kind: .image) {
                withAnimation { pending.append(PendingAttachment(attachment: saved, thumbnail: UIImage(data: compressed))) }
                continue
            }

            guard let text = AttachmentStore.readableText(from: data) else {
                notice = "«\(name)» — бинарный файл, его нельзя прочитать как текст"
                continue
            }
            if let saved = AttachmentStore.save(data: Data(text.utf8), name: name, mime: mime, kind: .file) {
                withAnimation { pending.append(PendingAttachment(attachment: saved, thumbnail: nil)) }
            }
        }
    }
}

// ── Шапка ───────────────────────────────────────────────────
struct TopBar: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var cloud: CloudController
    let onChats: () -> Void
    let onSettings: () -> Void
    var onCloud: () -> Void = {}

    private var live: Bool { store.settings.isConfigured || store.demoMode }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onChats) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.panel.opacity(0.7)))
            }
            Spacer(minLength: 0)

            Button(action: onSettings) {
                HStack(spacing: 7) {
                    StatusDot(on: live)
                    Text(store.settings.model)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if store.isStreaming {
                        Text("\(store.streamingSeconds)с")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textMute)
                            .transition(.opacity)
                    } else {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.textMute)
                    }
                }
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(
                    Capsule().fill(Theme.panel.opacity(0.85))
                        .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
                )
            }

            Spacer(minLength: 0)
            Button(action: onCloud) {
                Image(systemName: cloud.isSignedIn ? "cloud.fill" : "cloud")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(cloud.isSignedIn ? Theme.accent : Theme.textDim)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.panel.opacity(0.7)))
            }
            Button(action: { _ = store.newChat() }) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 38, height: 38)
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
    var onSuggestionCloud: () -> Void = {}
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var cloud: CloudController

    private var live: Bool { store.settings.isConfigured || store.demoMode }

    var body: some View {
        VStack(spacing: 0) {
            OrbView(size: 104)
                .padding(.top, 16)
                .padding(.bottom, 14)

            Text(live ? "Чем помочь?" : "Привет")
                .font(.system(size: 27, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.text)

            Text(live
                 ? "Спроси что угодно — можно с фото и файлом"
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

            if !store.settings.isConfigured && !cloud.isSignedIn {
                Button(action: onSuggestionCloud) {
                    HStack(spacing: 7) {
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 12))
                        Text("Поднять codex в облаке")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 16)
                    .frame(height: 42)
                    .background(
                        Capsule().fill(Theme.accent.opacity(0.16))
                            .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.4), lineWidth: 1))
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 16)
            }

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
    var pending: [PendingAttachment] = []
    var onRemove: (PendingAttachment) -> Void = { _ in }
    var onAddPhoto: () -> Void = {}
    var onAddFile: () -> Void = {}
    let onSend: (String) -> Void
    let onStop: () -> Void

    @State private var showSources = false

    private var canSend: Bool {
        let hasText = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return (hasText || !pending.isEmpty) && !store.isStreaming
    }

    var body: some View {
        VStack(spacing: 0) {
            if !pending.isEmpty {
                AttachmentShelf(items: pending, onRemove: onRemove)
                    .padding(.bottom, 6)
            }

            HStack(alignment: .bottom, spacing: 8) {
                // «плюс» раскрывает два источника: фото и файлы
                Button {
                    Haptics.tap()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { showSources.toggle() }
                } label: {
                    Image(systemName: showSources ? "xmark" : "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textDim)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.panel))
                        .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1))
                        .rotationEffect(.degrees(showSources ? 90 : 0))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 2)

                TextField(pending.isEmpty ? "Спроси что-нибудь…" : "Подпись к вложению…",
                          text: $draft, axis: .vertical)
                    .font(.system(size: store.settings.fontSize))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1...5)
                    .focused(focused)
                    .padding(.vertical, 9)
                    .padding(.leading, 4)
                    .submitLabel(store.settings.sendOnEnter ? .send : .return)
                    .onSubmit {
                        guard store.settings.sendOnEnter, canSend else { return }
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

            if showSources {
                HStack(spacing: 8) {
                    sourceButton(title: "Фото", system: "photo.on.rectangle.angled") {
                        showSources = false
                        onAddPhoto()
                    }
                    sourceButton(title: "Файл", system: "doc.badge.plus") {
                        showSources = false
                        onAddFile()
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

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

    private func sourceButton(title: String, system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: system).font(.system(size: 13))
                Text(title).font(.system(size: 13.5, weight: .medium))
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(
                Capsule().fill(Theme.panel)
                    .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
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
