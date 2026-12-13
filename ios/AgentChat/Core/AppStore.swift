import Foundation
import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Один поток состояния: настройки, чаты, стриминг, агент.
//
//  Порядок в send() важен: сначала сообщение пользователя и пузырь
//  ответа появляются на экране, потом уже идёт сеть. Раньше между
//  нажатием и первым словом была пауза — экран ждал, пока закончатся
//  все приготовления. Теперь интерфейс обновляется в тот же кадр.
// ─────────────────────────────────────────────────────────────

@MainActor
final class AppStore: ObservableObject {

    // ── Публичное состояние ──────────────────────────────────
    @Published var settings: Settings { didSet { persistSettings() } }
    @Published var chats: [Chat] = []
    @Published var activeChatID: UUID?
    @Published var isStreaming = false
    @Published var errorText: String?
    @Published var demoMode = false
    @Published var models: [String] = KnownModels.fallback
    @Published var modelsRefreshing = false
    @Published var streamingSeconds = 0
    /// Что агент делает прямо сейчас — показываем в шапке чата.
    @Published var agentActivity: String?
    /// Приблизительный расход токенов за сессию: запросы и ответы.
    @Published var tokensIn = 0
    @Published var tokensOut = 0

    // ── Служебное ────────────────────────────────────────────
    private var streamTask: Task<Void, Never>?
    private(set) var lastFailedPrompt: String?
    private var persistTask: Task<Void, Never>?
    private var lastPersisted: Settings?

    private enum Keys {
        static let chats = "agentchat.chats.v2"
        static let active = "agentchat.active.v2"
        static let cfg = "agentchat.settings.v2"
        static let keychainAccount = "agentrouter-key"
    }

    init() {
        var loaded = Settings()
        if let data = UserDefaults.standard.data(forKey: Keys.cfg),
           let decoded = try? JSONDecoder().decode(Settings.self, from: data) {
            loaded = decoded
        }
        loaded.apiKey = Keychain.get(Keys.keychainAccount)
        self.settings = loaded
        self.lastPersisted = loaded

        if let data = UserDefaults.standard.data(forKey: Keys.chats),
           let decoded = try? JSONDecoder().decode([Chat].self, from: data) {
            chats = decoded
        }
        if let raw = UserDefaults.standard.string(forKey: Keys.active),
           let id = UUID(uuidString: raw) {
            activeChatID = id
        }
        if chats.isEmpty { _ = newChat(mode: .chat) }
        if activeChatID == nil { activeChatID = chats.first?.id }

        if loaded.isConfigured {
            Task { await refreshModels() }
        }
    }

    // ── Текущий чат ──────────────────────────────────────────
    var activeChat: Chat? {
        guard let id = activeChatID else { return nil }
        return chats.first { $0.id == id }
    }

    var messages: [ChatMessage] { activeChat?.messages ?? [] }
    var activeIndex: Int? {
        guard let id = activeChatID else { return nil }
        return chats.firstIndex { $0.id == id }
    }
    var isAgentChat: Bool { activeChat?.isAgent ?? false }

    // ── Чаты ─────────────────────────────────────────────────
    @discardableResult
    func newChat(mode: Chat.Mode) -> UUID {
        var chat = Chat()
        chat.mode = mode
        if mode == .agent {
            let name = "proj-\(Int(Date().timeIntervalSince1970))-\(Int.random(in: 100...999))"
            chat.workspaceID = name
            WorkspaceService.ensure(name)
        }
        chats.insert(chat, at: 0)
        activeChatID = chat.id
        persistChats()
        return chat.id
    }

    func select(_ id: UUID) { activeChatID = id; persistChats() }

    func delete(_ id: UUID) {
        if let chat = chats.first(where: { $0.id == id }) {
            for m in chat.messages { m.attachments.forEach(AttachmentStore.delete) }
            if let workspace = chat.workspaceID { WorkspaceService.deleteWorkspace(workspace) }
        }
        chats.removeAll { $0.id == id }
        if activeChatID == id { activeChatID = chats.first?.id }
        if chats.isEmpty { _ = newChat(mode: .chat) }
        persistChats()
    }

    func renameActive(title: String) {
        guard let i = activeIndex else { return }
        chats[i].title = title
        persistChats()
    }

    func deleteAllChats() {
        for chat in chats {
            for message in chat.messages { message.attachments.forEach(AttachmentStore.delete) }
            if let workspace = chat.workspaceID { WorkspaceService.deleteWorkspace(workspace) }
        }
        chats.removeAll()
        _ = newChat(mode: .chat)
        persistChats()
    }

    func clearActive() {
        guard let i = activeIndex else { return }
        for m in chats[i].messages { m.attachments.forEach(AttachmentStore.delete) }
        if let workspace = chats[i].workspaceID {
            WorkspaceService.deleteWorkspace(workspace)
            WorkspaceService.ensure(workspace)
        }
        chats[i].messages.removeAll()
        chats[i].title = ""
        persistChats()
    }

    /// Переключить режим у текущего чата. Агентскому сразу создаём папку.
    func setMode(_ mode: Chat.Mode) {
        guard let i = activeIndex, chats[i].mode != mode else { return }
        chats[i].mode = mode
        if mode == .agent, chats[i].workspaceID == nil {
            let name = "proj-\(Int(Date().timeIntervalSince1970))"
            chats[i].workspaceID = name
            WorkspaceService.ensure(name)
        }
        persistChats()
    }

    // ── Отправка ─────────────────────────────────────────────
    func send(_ text: String, attachments: [Attachment] = [], isRetry: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty, !isStreaming else { return }
        guard settings.isConfigured || demoMode else {
            errorText = "Сначала впиши ключ в настройках"
            Haptics.error()
            return
        }
        guard let index = activeIndex else { return }

        // 1. сразу показываем на экране — без ожиданий
        if !isRetry {
            chats[index].messages.append(
                ChatMessage(role: .user, text: trimmed, attachments: attachments)
            )
        }
        if chats[index].title.isEmpty {
            let base = trimmed.isEmpty ? (attachments.first?.name ?? "Вложение") : trimmed
            chats[index].title = String(base.prefix(40)).replacingOccurrences(of: "\n", with: " ")
        }
        chats[index].messages.append(ChatMessage(role: .assistant, text: "", model: settings.model))
        chats[index].lastActivity = Date()
        let replyIndex = chats[index].messages.count - 1
        persistChats()

        // 2. и только потом сеть
        Haptics.send()
        isStreaming = true
        streamingSeconds = 0
        errorText = nil
        lastFailedPrompt = nil
        agentActivity = nil

        streamTask = Task { [weak self] in
            guard let self else { return }
            let ticker = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { break }
                    self.streamingSeconds += 1
                }
            }
            defer { ticker.cancel() }
            do {
                try await self.run(replyAt: (index, replyIndex), prompt: trimmed)
            } catch is CancellationError {
                self.appendSuffix("\n\n_остановлено_", at: (index, replyIndex))
            } catch {
                let message = Self.explain(error)
                self.patch(at: (index, replyIndex)) { msg in
                    msg.text = message
                    msg.isError = true
                }
                self.errorText = Self.shortReason(error)
                self.lastFailedPrompt = trimmed
                Haptics.error()
            }
            if self.lastFailedPrompt == nil && !Task.isCancelled { Haptics.success() }
            self.isStreaming = false
            self.agentActivity = nil
            self.persistChats()
        }
    }

    private func run(replyAt position: (Int, Int), prompt: String) async throws {
        if activeChat?.isAgent == true {
            try await runAgent(replyAt: position, prompt: prompt)
        } else {
            try await streamReply(replyAt: position)
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
        agentActivity = nil
        Haptics.tap()
    }

    func regenerate() {
        guard !isStreaming, let i = activeIndex else { return }
        let msgs = chats[i].messages
        guard let lastUser = msgs.last(where: { $0.role == .user }) else { return }
        if let cut = chats[i].messages.lastIndex(where: { $0.role == .user }) {
            chats[i].messages.removeSubrange((cut + 1)..<chats[i].messages.count)
        }
        persistChats()
        send(lastUser.text, isRetry: true)
    }

    func retryLast() {
        guard let prompt = lastFailedPrompt, !isStreaming else { return }
        discardLastAssistant()
        lastFailedPrompt = nil
        errorText = nil
        send(prompt, isRetry: true)
    }

    private func discardLastAssistant() {
        guard let i = activeIndex, let last = chats[i].messages.last, last.role == .assistant else { return }
        chats[i].messages.removeLast()
    }

    // ── Список моделей ───────────────────────────────────────
    func refreshModels(base: String? = nil, key: String? = nil) async {
        guard !modelsRefreshing else { return }
        modelsRefreshing = true
        defer { modelsRefreshing = false }

        let useBase = (base ?? settings.baseURL).trimmedTrailingSlashes
        let useKey = (key ?? settings.apiKey).trimmingCharacters(in: .whitespaces)
        guard !useKey.isEmpty, let url = URL(string: useBase + "/models") else {
            errorText = "Нужны адрес и ключ"
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + useKey, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                errorText = "Модели: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
                return
            }
            let ids = (try? JSONDecoder().decode(ModelsResponse.self, from: data))?.data.map(\.id) ?? []
            if !ids.isEmpty { models = ids.sorted() }
        } catch {
            errorText = Self.shortReason(error)
        }
    }

    // ── Обычный чат ──────────────────────────────────────────
    private func streamReply(replyAt position: (Int, Int)) async throws {
        if demoMode || !settings.isConfigured {
            self.patch(at: position) { $0.isDemo = true }
            let sample = Demo.text()
            var shown = ""
            for chunk in sample.chunked(into: 3) {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 26_000_000)
                shown += chunk
                self.patch(at: position) { $0.text = shown }
            }
            return
        }

        let payload = OpenAIRequest(
            model: settings.model,
            messages: requestMessages(systemExtra: nil),
            stream: true,
            temperature: 0.7
        )
        let request = try buildRequest(payload)
        tokensIn += Self.approxTokens(payload.messages.map { message in
            if case .plain(let t) = message.content { return t }
            return ""
        }.joined(separator: " "))

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.status(http.statusCode, await FailureBody.message(bytes))
        }

        var collected = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let chunk = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if chunk.isEmpty || chunk == "[DONE]" { continue }
            guard let data = chunk.data(using: .utf8),
                  let delta = try? JSONDecoder().decode(StreamChunk.self, from: data) else { continue }
            if let piece = delta.choices.first?.delta.content, !piece.isEmpty {
                collected += piece
                self.patch(at: position) { $0.text = collected }
            }
        }

        tokensOut += Self.approxTokens(collected)
        if collected.isEmpty {
            self.patch(at: position) { msg in
                msg.text = "Модель вернула пустой ответ."
                msg.isError = true
            }
        }
    }

    // ── Агент ────────────────────────────────────────────────
    /// Цикл: модель просит действие → выполняем → отдаём результат → снова.
    /// Максимум 12 кругов, все вызовы из одного ответа выполняются.
    ///
    /// Главное, что здесь исправлено: агент больше не «заканчивается»
    /// на первой же просьбе вызвать инструмент. Если модель вместо блока
    /// ```tool написала нативный вызов функции (или JSON), мы его понимаем;
    /// если блоки вообще не пришли — просим модель продолжить, а не
    /// оставляем пользователя с оборванным текстом.
    private func runAgent(replyAt position: (Int, Int), prompt: String) async throws {
        guard let workspace = activeChat?.workspaceID else { throw APIError.badResponse }
        WorkspaceService.ensure(workspace)
        let runner = AgentRunner(workspaceID: workspace)

        var systemExtra = AgentProtocol.systemPrompt(
            project: activeChat?.displayTitle ?? "проект",
            outline: WorkspaceService.outline(workspace),
            canRun: false
        )
        var transcript: [String] = []
        var finalText = ""
        var madeChanges = false
        var lastError: String?
        var nudges = 0
        var executed = 0

        for round in 0..<12 {
            try Task.checkCancellation()
            agentActivity = round == 0 ? "думает" : "продолжает"

            let answer: String
            do {
                answer = try await complete(systemExtra: systemExtra, extraTurns: transcript)
            } catch let error as APIError {
                if case .badResponse = error {
                    if executed > 0 || !finalText.isEmpty { break }
                    lastError = "Модель ответила не тем, что ожидалось."
                    break
                }
                throw error
            }

            let parsed = AgentProtocol.parse(answer, workspace: workspace)

            if !parsed.prose.isEmpty {
                finalText = parsed.prose
                self.patch(at: position) { $0.text = finalText }
            }

            if parsed.calls.isEmpty {
                // Чистый текст без действий — нормальный финал.
                // Но если модель обрезалась на полуслове, просим продолжить.
                if finalText.isEmpty {
                    nudges += 1
                    transcript.append("СИСТЕМА: ответ пришёл пустым. Напиши, что ты сделал или собираешься сделать, обычным текстом.")
                    if nudges > 2 { break }
                    continue
                }
                if Self.looksTruncated(finalText) && nudges < 2 {
                    nudges += 1
                    transcript.append("СИСТЕМА: твой прошлый ответ оборвался на полуслове. Продолжи его и, если нужно, вызови инструмент.")
                    continue
                }
                break
            }
            nudges = 0

            // выполняем ВСЕ вызовы из ответа
            for call in parsed.calls {
                try Task.checkCancellation()
                let step = runner.perform(call)
                executed += 1
                if step.kind != .error { madeChanges = true }
                self.patch(at: position) { $0.steps.append(step) }
                agentActivity = "\(step.title) \(step.target)"

                transcript.append("ДЕЙСТВИЕ: \(call.tool) \(call.args["path"] ?? call.args["from"] ?? "")")
                let budget = call.tool == "read" ? Self.feedbackLimit : 600
                transcript.append("РЕЗУЛЬТАТ: " + runner.feedback(call, limit: budget))
            }

            // обновляем картину проекта для следующего круга
            systemExtra = AgentProtocol.systemPrompt(
                project: activeChat?.displayTitle ?? "проект",
                outline: WorkspaceService.outline(workspace),
                canRun: false
            )
        }

        // итог: пусто не оставляем никогда
        let steps = self.messages.last?.steps.count ?? 0
        if finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.patch(at: position) { msg in
                if steps > 0 {
                    msg.text = madeChanges
                        ? "Готово: в проекте \(steps) действий. Открой папку в шапке, чтобы посмотреть файлы."
                        : "Посмотрел проект: \(steps) действий без изменений."
                } else {
                    msg.text = lastError ?? "Модель не вернула ни текста, ни действий. Попробуй переформулировать запрос."
                    msg.isError = lastError != nil
                }
            }
        }
    }

    /// Сколько символов результата одного чтения отдаём модели.
    /// Раньше в один запрос уезжал весь файл целиком, и шлюз отвечал 400.
    private static let feedbackLimit = 4_000

    /// Похоже, что ответ оборвался на полуслове.
    static func looksTruncated(_ text: String) -> Bool {
        let tail = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard tail.count > 40 else { return false }
        guard let last = tail.last else { return false }
        let closers: Set<Character> = [".", "!", "?", ":", ")", "]", "}", ">", "`", "…", "\"", "'", "*"]
        return !closers.contains(last)
    }

    /// Один запрос без стриминга: агенту нужен целый ответ, чтобы разобрать
    /// блоки инструментов. Стриминг тут только мешает.
    private func complete(systemExtra: String, extraTurns: [String]) async throws -> String {
        if demoMode || !settings.isConfigured {
            return Demo.agentReply(hasProject: !(activeChat?.workspaceID.map {
                WorkspaceService.fileCount($0) == 0
            } ?? true))
        }

        var turns = requestMessages(systemExtra: systemExtra, includeAssistantPlaceholder: false)
        if !extraTurns.isEmpty {
            turns.append(.text(role: "user", content: extraTurns.joined(separator: "\n")))
        }

        tokensIn += Self.approxTokens(turns.map { message in
            if case .plain(let t) = message.content { return t }
            return "[вложение]"
        }.joined(separator: " "))

        let payload = OpenAIRequest(
            model: settings.model,
            messages: turns,
            stream: false,
            temperature: 0.4,
            max_tokens: 8_000
        )
        var request = try buildRequest(payload)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.status(http.statusCode, String(data: data, encoding: .utf8))
        }

        // Шлюзы ведут себя по-разному: один вернёт JSON, другой — поток SSE
        // даже на stream:false, третий просто текст. Раньше мы понимали
        // только первый вариант и падали с «неожиданный ответ шлюза».
        let text = String(decoding: data, as: UTF8.self)
        if let content = Self.extractContent(from: text), !content.isEmpty {
            tokensOut += Self.approxTokens(content)
            return content
        }
        throw APIError.badResponse
    }

    /// Достаём текст ответа из любого из трёх форматов.
    static func extractContent(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. обычный JSON
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(CompletionResponse.self, from: data) {
            return decoded.choices.first?.message.content
        }

        // 2. поток SSE: собираем все delta.content
        if trimmed.contains("data:") {
            var out = ""
            for line in trimmed.split(separator: "\n") {
                let s = line.trimmingCharacters(in: .whitespaces)
                guard s.hasPrefix("data:") else { continue }
                let chunk = s.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if chunk.isEmpty || chunk == "[DONE]" { continue }
                guard let d = chunk.data(using: .utf8),
                      let delta = try? JSONDecoder().decode(StreamChunk.self, from: d),
                      let piece = delta.choices.first?.delta.content else { continue }
                out += piece
            }
            return out.isEmpty ? nil : out
        }

        // 3. голый текст (некоторые прокси так отвечают)
        if !trimmed.hasPrefix("{") && !trimmed.hasPrefix("[") { return trimmed }
        return nil
    }

    // ── Транспорт ────────────────────────────────────────────
    private func requestMessages(systemExtra: String?,
                                 includeAssistantPlaceholder: Bool = true) -> [WireMessage] {
        var out: [WireMessage] = []
        var system = settings.systemPrompt.trimmingCharacters(in: .whitespaces)
        if let extra = systemExtra, !extra.isEmpty {
            system = system.isEmpty ? extra : system + "\n\n" + extra
        }
        if !system.isEmpty {
            out.append(.text(role: "system", content: system))
        }
        let visible = includeAssistantPlaceholder ? messages : messages.dropLast()
        for m in visible where !m.isError && (!m.isEmpty || !m.attachments.isEmpty) {
            if m.attachments.isEmpty {
                out.append(.text(role: m.role.rawValue, content: m.text))
            } else {
                out.append(.rich(role: m.role.rawValue, text: m.text, attachments: m.attachments))
            }
        }
        return out
    }

    /// Грубая, но устойчивая оценка: ~4 символа на токен для латиницы,
    /// для кириллицы ближе к 2.5. Точный расход шлюз не всегда отдаёт.
    static func approxTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let cyrillic = text.unicodeScalars.filter { $0.value >= 0x0400 && $0.value <= 0x04FF }.count
        let other = text.count - cyrillic
        return Int(Double(other) / 4.0 + Double(cyrillic) / 2.5)
    }

    private func buildRequest(_ payload: OpenAIRequest) throws -> URLRequest {
        guard let url = URL(string: settings.baseURL.trimmedTrailingSlashes + "/chat/completions") else {
            throw APIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + settings.apiKey.trimmingCharacters(in: .whitespaces),
                         forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 180
        request.httpBody = try JSONEncoder().encode(payload)
        return request
    }

    // ── Правка сообщений ─────────────────────────────────────
    private func patch(at position: (Int, Int), _ change: (inout ChatMessage) -> Void) {
        let (chatIndex, msgIndex) = position
        guard chats.indices.contains(chatIndex),
              chats[chatIndex].messages.indices.contains(msgIndex) else { return }
        change(&chats[chatIndex].messages[msgIndex])
    }

    private func appendSuffix(_ suffix: String, at position: (Int, Int)) {
        patch(at: position) { $0.text += suffix }
    }

    // ── Ошибки по-человечески ────────────────────────────────
    static func shortReason(_ error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .status(let code, _): return "шлюз ответил HTTP \(code)"
            case .badURL: return "некорректный адрес API"
            case .badResponse: return "неожиданный ответ шлюза"
            }
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet: return "нет интернета"
            case .timedOut: return "шлюз не ответил вовремя"
            default: return "сеть: \(url.localizedDescription)"
            }
        }
        return error.localizedDescription
    }

    static func explain(_ error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .badURL:
                return "Адрес API выглядит некорректно.\n\nПроверь Base URL — например `https://agentrouter.org/v1`."
            case .status(let code, let detail):
                if let human = Self.humanGatewayError(code: code, raw: detail) { return human }
                let tail = (detail?.isEmpty == false) ? "\n\nОтвет шлюза: \(detail!)" : ""
                switch code {
                case 401: return "401 — ключ не подошёл или закончился.\n\nПроверь ключ в настройках: он должен быть активен и с доступом к выбранной модели." + tail
                case 403: return "403 — доступ запрещён. Возможно ограничение по региону или группе аккаунта." + tail
                case 404: return "404 — путь не найден. Проверь, что в Base URL есть `/v1`." + tail
                case 429: return "429 — слишком много запросов или кончилась квота." + tail
                case 402: return "402 — на аккаунте закончился баланс." + tail
                case 503: return "503 — для этой модели нет доступных каналов. Проверь название в настройках." + tail
                default: return "Шлюз ответил HTTP \(code)." + tail
                }
            case .badResponse:
                return "Неожиданный ответ шлюза."
            }
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet: return "Нет подключения к интернету."
            case .timedOut: return "Шлюз не ответил вовремя."
            case .cannotFindHost, .cannotConnectToHost: return "Не удалось соединиться с адресом из настроек."
            case .secureConnectionFailed: return "Ошибка защищённого соединения (TLS)."
            default: return "Сеть: \(url.localizedDescription)"
            }
        }
        return error.localizedDescription
    }

    /// Шлюз присылает структурированный отказ: {"status":400,"title":…,"detail":…}.
    /// Раньше показывали сырой JSON — теперь переводим в понятную фразу.
    static func humanGatewayError(code: Int, raw: String?) -> String? {
        guard let raw, !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let detail = (json["detail"] as? String) ?? (json["message"] as? String) ?? ""
        let title = (json["title"] as? String) ?? ""

        if detail.localizedCaseInsensitiveContains("DEGRADED")
            || detail.localizedCaseInsensitiveContains("cannot be invoked") {
            return """
            Модель временно недоступна на стороне шлюза.

            Это не ошибка приложения: у функции, которая обслуживает эту модель, статус DEGRADED — она не работает прямо сейчас. Обычно проходит за несколько минут.

            Что можно сделать:
            · нажать «Ответить заново» через пару минут;
            · сменить модель в шапке — доступность у моделей разная.

            Ответ шлюза: \(detail)
            """
        }

        if code == 400, !detail.isEmpty {
            return "Шлюз отклонил запрос: \(title.isEmpty ? "400" : title).\n\n\(detail)"
        }
        return nil
    }

    /// Похоже ли, что дело в модели, а не в ключе и сети.
    static func looksLikeModelIssue(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.contains("degraded") || t.contains("cannot be invoked")
            || t.contains("503") || t.contains("недоступна на стороне")
    }

    /// Следующая модель из списка — на случай, когда текущая не обслуживается.
    func switchToNextModel() {
        let all = models.isEmpty ? KnownModels.fallback : models
        guard let index = all.firstIndex(of: settings.model), all.count > 1 else { return }
        var updated = settings
        updated.model = all[(index + 1) % all.count]
        settings = updated
        Haptics.tap()
    }

    // ── Сохранение ───────────────────────────────────────────
    private func persistSettings() { schedulePersist() }

    private func schedulePersist() {
        guard settings != lastPersisted else { return }
        persistTask?.cancel()
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self.writeSettings()
        }
    }

    private func writeSettings() {
        guard settings != lastPersisted else { return }
        lastPersisted = settings
        Keychain.set(settings.apiKey, for: Keys.keychainAccount)
        var safe = settings
        safe.apiKey = ""
        if let data = try? JSONEncoder().encode(safe) {
            UserDefaults.standard.set(data, forKey: Keys.cfg)
        }
    }

    func flushSettings() {
        persistTask?.cancel()
        writeSettings()
    }

    private func persistChats() {
        if let data = try? JSONEncoder().encode(chats) {
            UserDefaults.standard.set(data, forKey: Keys.chats)
        }
        UserDefaults.standard.set(activeChatID?.uuidString ?? "", forKey: Keys.active)
    }
}

// ── Транспорт ────────────────────────────────────────────────
struct WireMessage: Encodable {
    let role: String
    let content: Content

    enum Content: Encodable {
        case plain(String)
        case parts([Part])

        func encode(to encoder: Encoder) throws {
            var box = encoder.singleValueContainer()
            switch self {
            case .plain(let text): try box.encode(text)
            case .parts(let parts): try box.encode(parts)
            }
        }
    }

    enum Part: Encodable {
        case text(String)
        case image(dataURL: String)
        case file(name: String, text: String)

        private enum CodingKeys: String, CodingKey { case type, text, image_url, name }

        func encode(to encoder: Encoder) throws {
            var box = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .text(let text):
                try box.encode("text", forKey: .type)
                try box.encode(text, forKey: .text)
            case .image(let dataURL):
                try box.encode("image_url", forKey: .type)
                try box.encode(["url": dataURL], forKey: .image_url)
            case .file(let name, let text):
                try box.encode("file", forKey: .type)
                try box.encode(name, forKey: .name)
                try box.encode(text, forKey: .text)
            }
        }
    }

    static func text(role: String, content: String) -> WireMessage {
        WireMessage(role: role, content: .plain(content))
    }

    static func rich(role: String, text: String, attachments: [Attachment]) -> WireMessage {
        var parts: [Part] = []
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append(.text(trimmed)) }

        for attachment in attachments {
            if attachment.isImage,
               let data = AttachmentStore.data(for: attachment) {
                let mime = attachment.mimeType.hasPrefix("image/") ? attachment.mimeType : "image/jpeg"
                parts.append(.image(dataURL: "data:\(mime);base64,\(data.base64EncodedString())"))
            } else if let content = AttachmentStore.text(for: attachment),
                      attachment.byteCount <= 400_000 {
                parts.append(.file(name: attachment.name, text: content))
            }
        }
        return WireMessage(role: role, content: .parts(parts.isEmpty ? [.text("")] : parts))
    }
}

struct OpenAIRequest: Encodable {
    let model: String
    let messages: [WireMessage]
    let stream: Bool
    let temperature: Double
    /// Нужен агенту: ответ с файлом целиком в 1024 токена не влезает,
    /// модель обрывается на полуслове. Шлюз поле понимает, лишним не будет.
    var max_tokens: Int? = nil
}

// ── Ответы шлюза ─────────────────────────────────────────────
enum APIError: Error {
    case badURL
    case badResponse
    case status(Int, String? = nil)
}

struct ModelsResponse: Decodable {
    struct Item: Decodable { let id: String }
    let data: [Item]
}

struct CompletionResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message
    }
    let choices: [Choice]
}

struct StreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable { let content: String? }
        let delta: Delta
    }
    let choices: [Choice]
}

enum FailureBody {
    /// Тело отказа читаем один раз и достаём `error.message`.
    static func message(_ bytes: URLSession.AsyncBytes) async -> String? {
        var buffer: [UInt8] = []
        var iter = bytes.makeAsyncIterator()
        while buffer.count < 4096, let byte = try? await iter.next() { buffer.append(byte) }
        guard !buffer.isEmpty else { return nil }
        let data = Data(buffer)
        struct Envelope: Decodable {
            struct Inner: Decodable { let message: String? }
            let error: Inner?
        }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.error?.message
    }
}

// ── Мелкие удобства ──────────────────────────────────────────
extension String {
    var trimmedTrailingSlashes: String {
        var s = self.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    func chunked(into size: Int) -> [String] {
        guard size > 0 else { return [self] }
        var result: [String] = []
        var index = startIndex
        while index < endIndex {
            let next = self.index(index, offsetBy: size, limitedBy: endIndex) ?? endIndex
            result.append(String(self[index..<next]))
            index = next
        }
        return result
    }
}
