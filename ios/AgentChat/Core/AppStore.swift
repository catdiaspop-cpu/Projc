import Foundation
import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Один поток для всего состояния: настройки, чаты, стриминг.
//  Экраны остаются тонкими, логика живёт здесь.
// ─────────────────────────────────────────────────────────────

@MainActor
final class AppStore: ObservableObject {

    // ── Публичное состояние ──────────────────────────────────
    @Published var settings: Settings {
        didSet { persistSettings() }
    }
    @Published var chats: [Chat] = []
    @Published var activeChatID: UUID?
    @Published var isStreaming = false
    @Published var errorText: String?
    @Published var demoMode = false
    /// Модели, доступные аккаунту. Пока не спросили — короткий список по умолчанию.
    @Published var models: [String] = KnownModels.fallback
    @Published var modelsRefreshing = false
    /// Сколько секунд уже идёт ответ — показываем в шапке.
    @Published var streamingSeconds = 0

    // ── Служебное ────────────────────────────────────────────
    private var streamTask: Task<Void, Never>?
    /// Текст последнего неудавшегося запроса — для кнопки «повторить».
    private(set) var lastFailedPrompt: String?

    /// GitHub-токен из входа — им приложение представляется мосту.
    private static let githubKeychain = "github-token"

    /// Чем авторизуемся: вписанный ключ, а на мосте — GitHub-токен.
    private var authToken: String {
        let key = settings.apiKey.trimmingCharacters(in: .whitespaces)
        return key.isEmpty ? Keychain.get(Self.githubKeychain) : key
    }

    private enum Keys {
        static let chats = "agentchat.chats.v1"
        static let active = "agentchat.active.v1"
        static let cfg = "agentchat.settings.v1"
        static let keychainAccount = "agentrouter-key"
    }

    init() {
        // настройки: несекретная часть в UserDefaults, ключ — в Keychain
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
        if chats.isEmpty { _ = newChat() }

        // первый запуск: сразу спрашиваем шлюз, какие модели есть у аккаунта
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

    // ── Управление чатами ────────────────────────────────────
    @discardableResult
    func newChat() -> UUID {
        let chat = Chat()
        chats.insert(chat, at: 0)
        activeChatID = chat.id
        persistChats()
        return chat.id
    }

    func select(_ id: UUID) {
        activeChatID = id
        persistChats()
    }

    func delete(_ id: UUID) {
        if let chat = chats.first(where: { $0.id == id }) {
            for m in chat.messages { m.attachments.forEach(AttachmentStore.delete) }
        }
        chats.removeAll { $0.id == id }
        if activeChatID == id { activeChatID = chats.first?.id }
        if chats.isEmpty { _ = newChat() }
        persistChats()
    }

    func renameActive(title: String) {
        guard let i = activeIndex else { return }
        chats[i].title = title
        persistChats()
    }

    /// Полная очистка: история, вложения, но ключи остаются.
    func deleteAllChats() {
        for chat in chats {
            for message in chat.messages {
                message.attachments.forEach(AttachmentStore.delete)
            }
        }
        chats.removeAll()
        _ = newChat()
        persistChats()
    }

    func clearActive() {
        guard let i = activeIndex else { return }
        for m in chats[i].messages { m.attachments.forEach(AttachmentStore.delete) }
        chats[i].messages.removeAll()
        chats[i].title = ""
        persistChats()
    }

    // ── Отправка ─────────────────────────────────────────────
    func send(_ text: String, attachments: [Attachment] = [], isRetry: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty, !isStreaming else { return }

        // не настроено и демо выключено — не отправляем «в пустоту»
        guard settings.isConfigured || demoMode else {
            errorText = "Сначала подключение в настройках"
            Haptics.error()
            return
        }
        guard activeIndex != nil else { return }

        let index = activeIndex!
        if !isRetry {
            chats[index].messages.append(
                ChatMessage(role: .user, text: trimmed, attachments: attachments)
            )
        }
        if chats[index].title.isEmpty {
            let base = trimmed.isEmpty ? (attachments.first?.name ?? "Вложение") : trimmed
            chats[index].title = String(base.prefix(42)).replacingOccurrences(of: "\n", with: " ")
        }
        chats[index].messages.append(ChatMessage(role: .assistant, text: "", model: settings.model))
        persistChats()

        let replyIndex = chats[index].messages.count - 1
        Haptics.send()
        isStreaming = true
        streamingSeconds = 0
        errorText = nil
        lastFailedPrompt = nil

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
                try await self.streamReply(replyAt: (index, replyIndex))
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
            self.persistChats()
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
        Haptics.tap()
    }

    /// Перегенерировать последний ответ: тот же вопрос, новый ответ.
    func regenerate() {
        guard !isStreaming, let i = activeIndex else { return }
        let msgs = chats[i].messages
        guard let lastUser = msgs.last(where: { $0.role == .user }) else { return }
        // срезаем всё после вопроса
        if let cut = chats[i].messages.lastIndex(where: { $0.role == .user }) {
            chats[i].messages.removeSubrange((cut + 1)..<chats[i].messages.count)
        }
        persistChats()
        send(lastUser.text, isRetry: true)
    }

    /// Повторить последний неудавшийся запрос: убираем пузырь с ошибкой
    /// и отправляем тот же текст заново.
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

    /// Забрать список моделей у шлюза: в настройках это одна кнопка,
    /// а не ручной ввод названия.
    func refreshModels(base: String? = nil, key: String? = nil) async {
        guard !modelsRefreshing else { return }
        modelsRefreshing = true
        defer { modelsRefreshing = false }

        let useBase = (base ?? settings.baseURL).trimmedTrailingSlashes
        let useKey = (key ?? settings.apiKey).isEmpty ? authToken : (key ?? settings.apiKey)
        guard !useKey.trimmingCharacters(in: .whitespaces).isEmpty,
              let url = URL(string: useBase + "/models") else {
            errorText = "Сначала подключи GitHub"
            return
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer " + useKey.trimmingCharacters(in: .whitespaces), forHTTPHeaderField: "Authorization")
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

    private func streamReply(replyAt position: (Int, Int)) async throws {
        // демо-режим: показываем, как это выглядит, без сети и ключа
        if demoMode || !settings.isConfigured {
            self.patch(at: position) { $0.isDemo = true }
            let sample = Demo.text()
            var shown = ""
            for chunk in sample.chunked(into: 3) {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 28_000_000)
                shown += chunk
                self.patch(at: position) { $0.text = shown }
            }
            return
        }

        let payload = OpenAIRequest(
            model: settings.model,
            messages: requestMessages(),
            stream: true,
            temperature: 0.7
        )
        let request = try buildRequest(payload)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            // 401 без объяснения — это и был наш главный баг.
            // Мост теперь всегда пишет причину, поэтому показываем её.
            throw APIError.status(http.statusCode, await FailureBody.message(bytes))
        }

        var buffer = ""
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
                buffer = collected
                self.patch(at: position) { $0.text = buffer }
            }
        }

        if collected.isEmpty {
            self.patch(at: position) { msg in
                msg.text = "Модель вернула пустой ответ."
                msg.isError = true
            }
        }
    }

    private func requestMessages() -> [WireMessage] {
        var out: [WireMessage] = []
        if !settings.systemPrompt.trimmingCharacters(in: .whitespaces).isEmpty {
            out.append(.text(role: "system", content: settings.systemPrompt))
        }
        for m in messages where !m.isError && (!m.isEmpty || !m.attachments.isEmpty) {
            if m.attachments.isEmpty {
                out.append(.text(role: m.role.rawValue, content: m.text))
            } else {
                out.append(.rich(role: m.role.rawValue, text: m.text, attachments: m.attachments))
            }
        }
        return out
    }

    private func buildRequest(_ payload: OpenAIRequest) throws -> URLRequest {
        guard let url = URL(string: settings.baseURL.trimmedTrailingSlashes + "/chat/completions") else {
            throw APIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + authToken, forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 120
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

    /// Короткая строка для тоста: полное объяснение остаётся в пузыре.
    static func shortReason(_ error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .status(let code, _): return "мост ответил HTTP \(code)"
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

    // ── Ошибки по-человечески ────────────────────────────────
    static func explain(_ error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .badURL:
                return "Адрес API выглядит некорректно.\n\nПроверь Base URL — для agentrouter это `https://agentrouter.org/v1`."
            case .status(let code, let detail):
                if let detail, !detail.isEmpty {
                    switch code {
                    case 401:
                        return "401 — мост не пустил.\n\n\(detail)\n\nЧто делать: настройки → «Войти через GitHub» под владельцем окружения, затем «Проверить связь»."
                    case 404:
                        return "404 — по этому адресу никто не слушает.\n\n\(detail)\n\nЧто делать: настройки → «Пересоздать окружение с нуля»."
                    case 502:
                        return "502 — мост жив, но шлюз отказал.\n\n\(detail)"
                    default:
                        return "HTTP \(code).\n\n\(detail)"
                    }
                }
                switch code {
                case 401:
                    return "401 — мост не принял токен.\n\nЧаще всего это значит: сессия моста не знает ключ шлюза либо вход выполнен под другим GitHub-аккаунтом. Открой настройки → «Проверить связь»: там будет точная причина. Если причина неясна — «Пересоздать окружение с нуля»."
                case 403:
                    return "403 — доступ запрещён. Возможно, ограничение по региону или группе аккаунта."
                case 404:
                    return "404 — путь не найден. Проверь, что в Base URL есть `/v1`."
                case 429:
                    return "429 — слишком много запросов или закончилась квота на этот период."
                case 402:
                    return "402 — на аккаунте закончился баланс."
                case 503:
                    return "503 — нет доступных каналов для этой модели. Проверь название или выбери другую."
                default:
                    return "Ошибка шлюза: HTTP \(code)."
                }
            case .badResponse:
                return "Неожиданный ответ от шлюза."
            }
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet:
                return "Нет подключения к интернету."
            case .timedOut:
                return "Шлюз не ответил вовремя."
            case .cannotFindHost, .cannotConnectToHost:
                return "Не удалось соединиться с адресом из настроек."
            case .secureConnectionFailed:
                return "Ошибка защищённого соединения (TLS)."
            default:
                return "Сеть: \(url.localizedDescription)"
            }
        }
        return error.localizedDescription
    }

    // ── Сохранение ───────────────────────────────────────────
    /// Настройки меняются на каждый символ в поле, а запись в Keychain —
    /// синхронная операция с файловой системой. Раньше это делалось на каждое
    /// нажатие клавиши: отсюда заметные лаги в настройках. Теперь запись
    /// отложена на полсекунды и пропускается, если ничего не изменилось.
    private func persistSettings() {
        schedulePersist()
    }

    private var persistTask: Task<Void, Never>?
    private var lastPersisted: Settings?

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
        safe.apiKey = ""   // в UserDefaults ключ не пишем
        if let data = try? JSONEncoder().encode(safe) {
            UserDefaults.standard.set(data, forKey: Keys.cfg)
        }
    }

    /// Сохранить немедленно: вызывается при закрытии настроек и уходе в фон.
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

/// Сообщение в том виде, в каком его понимает OpenAI-совместимый шлюз:
/// текст строкой, а вложения — массивом частей.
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
                // формат берём из сохранённого файла, а не наугад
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
}

struct StreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable { let content: String? }
        let delta: Delta
    }
    let choices: [Choice]
}

enum APIError: Error {
    case badURL
    case badResponse
    /// HTTP-код и то, что сервер сам написал в error.message (если написал).
    case status(Int, String? = nil)
}

enum FailureBody {
    /// Тело отказа читаем один раз и достаём `error.message` — мост теперь
    /// всегда объясняет 401 словами, и эти слова надо показать, а не терять.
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
