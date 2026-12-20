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
    /// лента прижата к низу: только тогда следуем за новыми словами
    @State private var atBottom = true

    let onSettings: () -> Void
    let onChats: () -> Void
    var onProject: () -> Void = {}
    var onHub: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            TopBar(onChats: onChats, onSettings: onSettings, onProject: onProject, onHub: onHub)
            messageList
            Composer(
                draft: $draft,
                focused: $inputFocused,
                pending: pending,
                onRemove: remove,
                onAddPhoto: { showPhotos = true },
                onAddFile: { showFiles = true },
                onSend: send,
                onStop: store.stop
            )
        }
        .overlay(alignment: .top) { errorToast }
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
        .overlay(alignment: .bottom) { noticeToast }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: store.errorText)
        .animation(.easeOut(duration: 0.2), value: notice)
        .task(id: store.errorText) {
            guard store.errorText != nil else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { store.errorText = nil }
        }
        .simultaneousGesture(edgeSwipe)
    }

    // ── Лента сообщений: разбита на части, иначе компилятор сдаётся ──
    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: store.settings.compactMode ? 8 : 14) {
                    if store.messages.isEmpty {
                        HeroBlock(onSuggestion: send, onNewAgent: { store.setMode(.agent) })
                            .padding(.top, 12)
                    } else {
                        ForEach(store.messages) { message in
                            bubble(for: message)
                        }
                    }
                    // Один индикатор на ленту: белые точки + что происходит.
                    // Раньше их было три (пузырь, think, шаги) — рябило.
                    if store.isStreaming {
                        HStack(spacing: 8) {
                            TypingDots(size: 3.6)
                                .frame(width: 18, height: 18)
                            Text(store.agentActivity ?? "отвечает…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textMute)
                                .lineLimit(1)
                                .contentTransition(.opacity)
                            Spacer()
                        }
                        .padding(.horizontal, 6)
                        .transition(.opacity)
                    }
                    // якорь внизу: пока он в кадре — следуем за ответом
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: BottomOffsetKey.self,
                            value: geo.frame(in: .global).maxY
                        )
                    }
                    .frame(height: 1)
                    .id("bottom")
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
            .coordinateSpace(name: "feed")
            .scrollDismissesKeyboard(.interactively)
            .onPreferenceChange(BottomOffsetKey.self) { bottom in
                // Якорь в глобальных координатах: «внизу» — когда он реально
                // виден над композером. Раньше считали в координатах контента,
                // флаг залипал, и лента насильно тащила вниз при генерации.
                let near = bottom < UIScreen.main.bounds.height - 90
                if near != atBottom { atBottom = near }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        // любое движение пальцем вверх — выключаем автопрокрутку
                        if value.translation.height < -6 && atBottom { atBottom = false }
                    }
            )
            .onChange(of: store.messages.count) { _, _ in
                guard atBottom else { return }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onChange(of: store.messages.last?.text) { _, _ in
                // без анимации: анимированный скролл во время генерации
                // «перетягивал канат» с пальцем пользователя
                guard atBottom else { return }
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: store.messages.last?.steps.count ?? 0) { _, _ in
                guard atBottom else { return }
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .overlay(alignment: .bottom) {
                // только круглая стрелка, без подписи — ровно по центру
                if !atBottom && !store.messages.isEmpty {
                    Button {
                        Haptics.tap()
                        atBottom = true
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Theme.panelHigh))
                            .overlay(Circle().strokeBorder(Theme.strokeSoft, lineWidth: 1))
                            .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
            .animation(.easeOut(duration: 0.2), value: atBottom)
        }
    }

    private func bubble(for message: ChatMessage) -> some View {
        let isLastMessage = message.id == store.messages.last?.id
        return MessageBubble(
            message: message,
            streaming: store.isStreaming && isLastMessage,
            isLast: isLastMessage && !store.isStreaming,
            copied: copiedID == message.id,
            showTime: store.settings.showTimestamps,
            onCopy: { copy(message) },
            onRegenerate: { store.regenerate() }
        )
        .riseIn()
        .id(message.id)
    }

    @ViewBuilder
    private var errorToast: some View {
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

    @ViewBuilder
    private var noticeToast: some View {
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
                .task {
                    try? await Task.sleep(nanoseconds: 3_200_000_000)
                    withAnimation { self.notice = nil }
                }
        }
    }

    private var edgeSwipe: some Gesture {
        DragGesture(minimumDistance: 18)
            .onEnded { value in
                if value.startLocation.x < 28, value.translation.width > 60 {
                    Haptics.tap()
                    onChats()
                }
            }
    }

    private func remove(_ item: PendingAttachment) {
        withAnimation { pending.removeAll { $0.id == item.id } }
        AttachmentStore.delete(item.attachment)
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

// ── Низ ленты ───────────────────────────────────────────────
private struct BottomOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// ── Шапка ───────────────────────────────────────────────────
/// Как в Gemini: слева меню, в центре «модель ▾», справа — новая тема и профиль.
struct TopBar: View {
    @EnvironmentObject private var store: AppStore
    let onChats: () -> Void
    let onSettings: () -> Void
    var onProject: () -> Void = {}
    var onHub: () -> Void = {}

    private var isAgent: Bool { store.activeChat?.isAgent ?? false }

    /// Короткое имя модели: без префикса провайдера, чтобы не резалось.
    private var shortModel: String {
        let raw = store.settings.model.isEmpty ? "модель" : store.settings.model
        return raw.split(separator: "/").last.map(String.init) ?? raw
    }

    private var tokenLabel: String {
        func short(_ n: Int) -> String {
            n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)"
        }
        return "↑\(short(store.tokensIn)) ↓\(short(store.tokensOut))"
    }

    var body: some View {
        HStack(spacing: 8) {
            // меню / история
            Button(action: onChats) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.panel))
            }
            .buttonStyle(.plain)

            // бренд + модель: плашка-болт, под именем — токены
            Button(action: onSettings) {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Theme.accentGradient)
                            .frame(width: 30, height: 30)
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(hex: 0x131603))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(shortModel)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.textMute)
                        }
                        Text((store.activeChat?.isAgent ?? false) ? "агент · проект и GitHub" : "чат · быстрый ответ")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.textMute)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button { onSettings() } label: { Label("Настройки", systemImage: "gearshape") }
            }

            Spacer(minLength: 4)

            if isAgent {
                Button(action: onProject) {
                    Image(systemName: Icons.folder)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.panel))
                }
                .buttonStyle(.plain)
            }

            // Пульт: системы и подключения
            Button(action: onHub) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.panel))
            }
            .buttonStyle(.plain)

            Button {
                Haptics.tap()
                _ = store.newChat(mode: isAgent ? .agent : .chat)
            } label: {
                Image(systemName: Icons.newChat)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.panel))
            }
            .buttonStyle(.plain)


        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }
}

// ── Переключатель режима ────────────────────────────────────
/// Две «таблетки» под полем ввода: обычный чат и агент с файлами.
struct ModeSwitch: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        HStack(spacing: 0) {
            pill("Чат", mode: .chat)
            pill("Агент", mode: .agent)
        }
        .padding(3)
        .background(Capsule().fill(Theme.panel.opacity(0.9)))
        .overlay(Capsule().strokeBorder(Theme.strokeSoft, lineWidth: 1))
    }

    private func pill(_ title: String, mode: Chat.Mode) -> some View {
        let active = (store.activeChat?.mode ?? .chat) == mode
        return Button {
            Haptics.tap()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                if !store.isStreaming { store.setMode(mode) }
            }
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? Color(hex: 0x131603) : Theme.textDim)
                .padding(.horizontal, 16)
                .frame(height: 28)
                .background(
                    Capsule().fill(active ? Theme.accent : .clear)
                )
        }
        .buttonStyle(.plain)
    }
}

// ── Стартовый экран ─────────────────────────────────────────
struct HeroBlock: View {
    let onSuggestion: (String) -> Void
    var onNewAgent: () -> Void = {}
    @EnvironmentObject private var store: AppStore

    private var live: Bool { store.settings.isConfigured || store.demoMode }
    private var isAgent: Bool { store.activeChat?.isAgent ?? false }

    private var suggestions: [(String, String)] {
        isAgent
            ? [
                ("Сделать сайт", "Сделай одностраничный сайт-визитку про кофейню: index.html со стилями внутри."),
                ("Найти в сети", "Найди через web_search актуальную документацию по SwiftUI NavigationStack и коротко перескажи главное."),
                ("GitHub Actions", "Посмотри через gh_runs последние запуски Actions в моём репозитории, упавшие разбери через gh_failures и предложи правки."),
                ("Посчитать", "Через python посчитай, сколько будет 17% годовых на 250000 за 3 года с ежемесячной капитализацией."),
              ]
            : Demo.suggestions
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)

            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.accentGradient)
                    .frame(width: 58, height: 58)
                    .shadow(color: Theme.accent.opacity(0.35), radius: 18, y: 6)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Color(hex: 0x131603))
            }

            Text(headline)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .padding(.top, 14)

            Text(subline)
                .font(.system(size: 13.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textMute)
                .padding(.top, 6)
                .padding(.horizontal, 30)

            // статус систем одной строкой: видно, что машина готова
            HStack(spacing: 6) {
                statusChip(icon: "terminal.fill",
                           text: store.python.ready ? "Python готов" : "Python не установлен",
                           ok: store.python.ready)
                statusChip(icon: "arrow.triangle.branch",
                           text: store.github.configured ? "GitHub подключён" : "GitHub не подключён",
                           ok: store.github.configured)
            }
            .padding(.top, 16)

            Spacer(minLength: 22)

            // карточки действий сеткой 2×2 — как стартовый экран продукта,
            // а не лента случайных чипов
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                ForEach(suggestions, id: \.0) { title, prompt in
                    Button {
                        Haptics.tap()
                        onSuggestion(prompt)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: suggestionIcon(title))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                            Text(title)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(Theme.panel)
                                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.strokeSoft, lineWidth: 1))
                        )
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 4)

            if !isAgent {
                Button {
                    Haptics.tap()
                    onNewAgent()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5))
                        Text("Режим агента: файлы и превью")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.textDim)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Capsule().fill(Theme.panel).opacity(0.9))
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }

            if !store.settings.isConfigured && !store.demoMode {
                Button(action: { store.demoMode = true }) {
                    Text("Показать демо без ключа")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textMute)
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 380)
    }

    private func statusChip(icon: String, text: String, ok: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(ok ? Theme.mint : Theme.textMute).frame(width: 6, height: 6)
            Image(systemName: icon).font(.system(size: 9.5))
            Text(text).font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(Theme.textDim)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(Theme.panel).overlay(Capsule().strokeBorder(Theme.strokeSoft, lineWidth: 1)))
    }

    private func suggestionIcon(_ title: String) -> String {
        switch title {
        case "Сделать сайт": return "globe"
        case "Найти в сети": return "magnifyingglass"
        case "GitHub Actions": return "arrow.triangle.branch"
        case "Посчитать": return "function"
        case "Лендинг": return "rectangle.on.rectangle"
        default: return "sparkles"
        }
    }

    private var headline: String {
        guard live else { return "Привет" }
        return isAgent ? "Что построим?" : "Чем помочь?"
    }

    private var subline: String {
        guard live else {
            return "Впиши ключ в настройках — ответы станут настоящими. Пока можно посмотреть демо."
        }
        return isAgent
            ? "Опиши проект — агент создаст файлы, и превью откроется сразу"
            : "Спроси что угодно — можно с фото и файлом"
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
                    Image(systemName: showSources ? Icons.close : "plus")
                        .font(.system(size: 17, weight: .light))
                        .foregroundStyle(Theme.textDim)
                        .frame(width: 34, height: 34)
                        .rotationEffect(.degrees(showSources ? 90 : 0))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 2)

                // клавиатура: первое нажатие — открыть, второе — спрятать
                Button {
                    Haptics.tap()
                    if focused.wrappedValue { focused.wrappedValue = false }
                    else { focused.wrappedValue = true }
                } label: {
                    Image(systemName: focused.wrappedValue ? "keyboard.chevron.compact.down" : "keyboard")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(focused.wrappedValue ? Theme.accent : Theme.textMute)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 2)

                TextField(pending.isEmpty ? "Спросить AgentChat" : "Подпись к вложению…",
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
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Theme.rose)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Theme.rose.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                } else {
                    Button {
                        onSend(draft)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(canSend ? Color(hex: 0x131603) : Theme.textMute)
                            .frame(width: 34, height: 34)
                            .background(
                                Circle().fill(canSend ? Theme.accent : Theme.panelHigh)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Theme.panel)
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(
                            focused.wrappedValue ? Theme.accent.opacity(0.5) : Theme.strokeSoft,
                            lineWidth: 1
                        )
                    )
            )
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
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

            ModeSwitch()
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 10)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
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
